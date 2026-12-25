package com.example.viewer_flutter.renderer.viewport

import android.view.SurfaceView
import com.example.viewer_flutter.renderer.city.VisualizationBackgroundCity
import com.example.viewer_flutter.renderer.environment.VisualizationEnvironment
import com.example.viewer_flutter.renderer.environment.VisualizationWaterReflection
import com.example.viewer_flutter.renderer.export.VisualizationMediaExporter
import com.example.viewer_flutter.renderer.export.VisualizationVideoExportPolicy
import com.example.viewer_flutter.renderer.geometry.TexturedGltfAsset
import com.example.viewer_flutter.renderer.library.VisualizationAssetLibrary
import com.example.viewer_flutter.renderer.lighting.SceneLightingDirector
import com.example.viewer_flutter.renderer.materials.MaterialFinish
import com.example.viewer_flutter.renderer.materials.ViewportMaterial
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Bridges Flutter MethodChannels (`lighting`, `materials`, `navigation`) to the
 * native viewport controllers without bloating [VisualizationSampleView].
 */
internal class VisualizationChannelBridge(
  messenger: BinaryMessenger?,
  platformViewId: Int,
  private val host: Host,
) {
  interface Host {
    val isDisposed: Boolean
    val isExporting: Boolean
    val hasSwapChain: Boolean
    val surface: SurfaceView
    val viewportWidth: Int
    val viewportHeight: Int
    val sample: TexturedGltfAsset?
    val exteriorEnvironment: VisualizationEnvironment?
    val backgroundCity: VisualizationBackgroundCity?
    val waterReflection: VisualizationWaterReflection?
    val windController: com.example.viewer_flutter.renderer.environment.WindController
    val mediaExporter: VisualizationMediaExporter?
    val lightingDirector: SceneLightingDirector
    val cameraRig: VisualizationCameraRig
    val touchController: VisualizationViewportTouchController
    val assetLibrary: VisualizationAssetLibrary

    fun applyMaterialChange(id: Int, preset: String?, finish: MaterialFinish? = null): Map<String, Any>?
    fun refreshExportReflection(width: Int, height: Int)
    fun onClayToggled(enabled: Boolean)
    fun onJoystickChanged(moving: Boolean)
    fun onSettleAndRender(frames: Int)
    fun onApplyMotionQuality()
    fun onRestoreViewportAfterExport()
    fun onRequestRender()
    fun setBackgroundCityEnabled(enabled: Boolean)
    fun configureBackgroundCity(heightScale: Float, roadsEnabled: Boolean, streetLightIntensity: Float)
    fun getModelTransform(): Map<String, Any>
    fun setModelTransform(x: Float, y: Float, z: Float, rotYDeg: Float, persist: Boolean = true): Map<String, Any>
    fun resetModelTransform(): Map<String, Any>
    fun snapModelToGround(): Map<String, Any>
    fun setActiveLibraryPlaceAsset(assetId: String?, multiStamp: Boolean, browseMode: Boolean, moveSelected: Boolean)
    fun placeLibraryAssetAtCameraTarget(assetId: String): Map<String, Any?>?
    fun dropLibraryAssetAt(assetId: String, nx: Float, ny: Float)
    fun placeLibraryBulkTest(assetId: String, count: Int): Map<String, Any?>?
    fun placeLibraryUniqueStressTest(count: Int): Map<String, Any?>
    fun placeLibraryDiverseShowcase(): Map<String, Any?>
    fun captureStudioPhoto(onComplete: (Result<Map<String, Any>>) -> Unit)
  }

  private val lightingChannel: MethodChannel? = messenger?.let {
    MethodChannel(it, "lumen/visualization_lighting")
  }
  private val materialChannel = messenger?.let {
    MethodChannel(it, "lumen/visualization_materials/$platformViewId")
  }
  private val navigationChannel = messenger?.let {
    MethodChannel(it, "lumen/visualization_navigation/$platformViewId")
  }

  init {
    setupLightingChannel()
    setupMaterialChannel()
    setupNavigationChannel()
  }

  private fun setupLightingChannel() {
    lightingChannel?.setMethodCallHandler { call, result ->
      if (host.isDisposed || host.isExporting) {
        result.success(null)
        return@setMethodCallHandler
      }
      when (call.method) {
        "getSunAngles" -> result.success(host.lightingDirector.getSunAngles())
        "setLighting" -> {
          val args = call.arguments as? Map<*, *>
          val preset = args?.get("preset") as? String ?: "daylight"
          val season = args?.get("season") as? String ?: "summer"
          val azimuth = (args?.get("azimuthDegrees") as? Number)?.toDouble() ?: 215.0
          val altitude = (args?.get("altitudeDegrees") as? Number)?.toDouble() ?: 46.0
          val exposureBias = (args?.get("exposureBias") as? Number)?.toDouble() ?: 0.0
          val cloudCover = (args?.get("cloudCover") as? Number)?.toFloat() ?: 0.45f
          val skyHaze = (args?.get("skyHaze") as? Number)?.toFloat() ?: 0.40f
          val skyWarmth = (args?.get("skyWarmth") as? Number)?.toFloat() ?: 0.50f
          val skyTint = args?.get("skyTint") as? String ?: "natural"
          host.lightingDirector.configureBuildingLights(
            density = (args?.get("buildingLightDensity") as? Number)?.toFloat(),
            intensity = (args?.get("buildingLightIntensity") as? Number)?.toFloat(),
            warmth = (args?.get("buildingLightWarmth") as? Number)?.toFloat(),
          )
          val reBakeShadows = args?.get("reBakeShadows") as? Boolean ?: false
          val interactive = args?.get("interactive") as? Boolean ?: false
          val animate = args?.get("animate") as? Boolean ?: !interactive
          host.lightingDirector.applyLighting(
            preset = preset,
            season = season,
            azimuthDegrees = azimuth,
            altitudeDegrees = altitude,
            exposureBias = exposureBias,
            reBakeShadows = reBakeShadows,
            cloudCover = cloudCover,
            skyHaze = skyHaze,
            skyWarmth = skyWarmth,
            skyTint = skyTint,
            interactive = interactive,
            animate = animate,
          )
          result.success(null)
        }
        "setGround" -> {
          host.exteriorEnvironment?.setSurface(call.arguments as? String ?: "site")
          host.onRequestRender()
          result.success(null)
        }
        "setBackgroundCity" -> {
          val enabled = call.arguments as? Boolean ?: false
          host.setBackgroundCityEnabled(enabled)
          host.waterReflection?.invalidate()
          host.onSettleAndRender(2)
          result.success(null)
        }
        "setCityConfig" -> {
          val args = call.arguments as? Map<*, *>
          val heightScale = (args?.get("heightScale") as? Number)?.toFloat() ?: 1.0f
          val roadsEnabled = args?.get("roadsEnabled") as? Boolean ?: true
          val streetLightIntensity = (args?.get("streetLightIntensity") as? Number)?.toFloat() ?: 1.0f
          host.configureBackgroundCity(heightScale, roadsEnabled, streetLightIntensity)
          host.waterReflection?.invalidate()
          host.onSettleAndRender(2)
          result.success(null)
        }
        "setPanMode" -> {
          host.touchController.panMode = call.arguments == true
          host.touchController.resetPointers()
          result.success(null)
        }
        "setOrbitPreferences" -> {
          val args = call.arguments as? Map<*, *>
          host.cameraRig.updateOrbitPreferences(
            orbitMode = args?.get("orbitMode") as? String,
            sensitivity = (args?.get("orbitSensitivity") as? Number)?.toDouble(),
            invertZoom = args?.get("invertZoom") as? Boolean,
            invertHorizontal = args?.get("invertHorizontalOrbit") as? Boolean,
            fov = (args?.get("cameraFov") as? Number)?.toDouble(),
          )
          result.success(null)
        }
        "setClayRender" -> {
          val clayEnabled = call.arguments == true
          host.lightingDirector.setClayMode(clayEnabled)
          host.onClayToggled(clayEnabled)
          result.success(null)
        }
        "setInteriorBackdrop" -> {
          val mode = (call.arguments as? String)?.trim().orEmpty().ifEmpty { "garden" }
          host.lightingDirector.setInteriorBackdrop(mode)
          host.onSettleAndRender(6)
          result.success(null)
        }
        "setWind" -> {
          val args = call.arguments as? Map<*, *>
          host.windController.configure(
            strength = (args?.get("strength") as? Number)?.toFloat(),
            directionDegrees = (args?.get("directionDegrees") as? Number)?.toFloat(),
            gustiness = (args?.get("gustiness") as? Number)?.toFloat(),
          )
          host.onRequestRender()
          result.success(null)
        }
        "setGrass" -> {
          val args = call.arguments as? Map<*, *>
          host.exteriorEnvironment?.configureGrass(
            enabled = args?.get("enabled") as? Boolean,
            density = (args?.get("density") as? Number)?.toFloat(),
            heightScale = (args?.get("heightScale") as? Number)?.toFloat(),
            dryness = (args?.get("dryness") as? Number)?.toFloat(),
          )
          host.onRequestRender()
          result.success(null)
        }
        "setTreeDensity" -> {
          val density = (call.arguments as? Number)?.toFloat() ?: 0.68f
          host.exteriorEnvironment?.setTreeDensity(density)
          host.onRequestRender()
          result.success(null)
        }
        "setTreeHeight" -> {
          val height = (call.arguments as? Number)?.toFloat() ?: 1.0f
          host.exteriorEnvironment?.setTreeHeight(height)
          host.onRequestRender()
          result.success(null)
        }
        "setTreeFamily" -> {
          val family = call.arguments as? String
          host.exteriorEnvironment?.setTreeFamily(family)
          host.onRequestRender()
          result.success(null)
        }
        else -> result.notImplemented()
      }
    }
  }

  private fun setupMaterialChannel() {
    materialChannel?.setMethodCallHandler { call, result ->
      if (host.isDisposed || host.isExporting) {
        result.success(null)
        return@setMethodCallHandler
      }
      when (call.method) {
        "catalog" -> result.success(ViewportMaterial.catalog())
        "setMode" -> {
          host.touchController.setMaterialMode(call.arguments == true)
          result.success(null)
        }
        "apply" -> {
          val id = call.argument<Int>("material")
          val settings = call.argument<Map<String, Number>>("finish")?.let {
            MaterialFinish.from(it["scale"], it["relief"], it["roughness"])
          }
          result.success(id?.let { host.applyMaterialChange(it, call.argument<String>("preset"), settings) })
        }
        "drop" -> {
          val preset = call.argument<String>("preset")
          val x = call.argument<Double>("x")
          val y = call.argument<Double>("y")
          if (preset == null || x == null || y == null || !host.touchController.canDropMaterialPick() ||
            x < 0 || x >= 1 || y < 0 || y >= 1 || !x.isFinite() || !y.isFinite()
          ) {
            result.success(null)
          } else {
            host.touchController.pickMaterial(
              (x * host.viewportWidth).toInt(),
              (y * host.viewportHeight).toInt(),
              cancelled = { result.success(null) },
            ) { selection ->
              val id = selection?.get("id") as? Int
              result.success(id?.let { host.applyMaterialChange(it, preset) })
            }
          }
        }
        else -> result.notImplemented()
      }
    }
  }

  private fun setupNavigationChannel() {
    navigationChannel?.setMethodCallHandler { call, result ->
      if (host.isDisposed) {
        result.success(null)
        return@setMethodCallHandler
      }
      if (host.isExporting && call.method != "cancelExport") {
        result.error("busy", "Video eksport ketmoqda", null)
        return@setMethodCallHandler
      }
      when (call.method) {
        "setWalk" -> {
          val enabling = call.arguments == true
          if (enabling) host.touchController.moveMode = false
          val active = host.cameraRig.setWalk(enabling)
          host.touchController.resetPointers()
          result.success(active)
        }
        "joystick" -> {
          val right = call.argument<Double>("right")?.takeIf { it.isFinite() } ?: 0.0
          val forward = call.argument<Double>("forward")?.takeIf { it.isFinite() } ?: 0.0
          val moving = host.cameraRig.setJoystick(right, forward)
          host.onJoystickChanged(moving)
          result.success(null)
        }
        "getRooms" -> {
          val list = host.cameraRig.interiorNavigator?.rooms?.map {
            mapOf("id" to it.id, "name" to it.name)
          } ?: emptyList()
          result.success(list)
        }
        "goToRoom" -> {
          val roomId = call.arguments as? String
          val room = host.cameraRig.interiorNavigator?.rooms?.firstOrNull { it.id == roomId }
          if (room != null) host.cameraRig.beginFlight(listOf(room.pose))
          result.success(room != null)
        }
        "getFloors" -> {
          val explorer = host.sample?.buildingExplorer
          result.success(
            mapOf(
              "count" to (explorer?.floorCount ?: 0),
              "labels" to (explorer?.floorLabels ?: emptyList<String>()),
              "selected" to explorer?.selectedFloorIndex,
              "explode" to (explorer?.targetExplode ?: 0f).toDouble(),
              "supportsExplode" to (explorer?.supportsExplode ?: false),
            ),
          )
        }
        "setExplode" -> {
          val amount = (call.arguments as? Number)?.toFloat() ?: 0f
          val explorer = host.sample?.buildingExplorer
          val prev = explorer?.targetExplode ?: 0f
          explorer?.setExplode(amount)
          if (explorer != null && host.cameraRig.walking == null) {
            if (prev < 0.05f && amount >= 0.35f) {
              explorer.explodedOverviewPose(host.cameraRig.orbit.yaw)?.let {
                host.cameraRig.beginFlight(listOf(it), durationNs = 900_000_000.0)
              }
            } else if (prev >= 0.35f && amount < 0.05f && explorer.selectedFloorIndex == null) {
              host.cameraRig.flyToOverview()
            }
          }
          host.waterReflection?.invalidate()
          host.onSettleAndRender(4)
          result.success(null)
        }
        "selectFloor" -> {
          val index = (call.arguments as? Number)?.toInt()
          val explorer = host.sample?.buildingExplorer
          explorer?.selectFloor(index)
          if (host.cameraRig.walking != null) host.cameraRig.setWalk(false)
          if (index != null) {
            explorer?.focusPoseForFloor(
              index = index,
              currentYaw = host.cameraRig.orbit.yaw,
              currentDistance = host.cameraRig.orbit.distance,
            )?.let {
              host.cameraRig.beginFlight(listOf(it), durationNs = 850_000_000.0)
            }
          } else {
            if (explorer != null && explorer.targetExplode > 0.05f) {
              explorer.explodedOverviewPose(host.cameraRig.orbit.yaw)?.let {
                host.cameraRig.beginFlight(listOf(it), durationNs = 850_000_000.0)
              }
            } else if (!host.cameraRig.flyToOverview()) {
              host.cameraRig.beginFlight(listOf(host.cameraRig.orbitPose()))
            }
          }
          host.waterReflection?.invalidate()
          host.onSettleAndRender(4)
          result.success(null)
        }
        "enterFloor" -> {
          val index = (call.arguments as? Number)?.toInt()
          val explorer = host.sample?.buildingExplorer
          val targetIndex = index ?: explorer?.selectedFloorIndex ?: 0
          explorer?.setExplode(0f)
          explorer?.selectFloor(targetIndex)
          val approachPose = explorer?.approachPoseForFloor(targetIndex, host.cameraRig.orbit.yaw)
          val walkPose = explorer?.walkPoseForFloor(targetIndex, host.cameraRig.orbit.yaw)
          if (walkPose != null) {
            host.cameraRig.beginFlight(listOfNotNull(approachPose, walkPose))
          }
          host.waterReflection?.invalidate()
          host.onSettleAndRender(4)
          result.success(walkPose != null)
        }
        "list", "save", "remove" -> {
          val library = host.cameraRig.bookmarks
          when (call.method) {
            "save" -> library?.save(call.arguments as? String, host.cameraRig.currentPose())
            "remove" -> (call.arguments as? String)?.let { library?.remove(it) }
          }
          result.success(library?.all()?.map { it.message() } ?: emptyList<Map<String, Any>>())
        }
        "travel" -> {
          val to = host.cameraRig.bookmarks?.all()?.firstOrNull { it.id == call.arguments }?.pose
          if (to != null) host.cameraRig.beginFlight(listOf(to))
          result.success(to != null)
        }
        "play" -> {
          val route = host.cameraRig.bookmarks?.tour().orEmpty()
          if (route.isNotEmpty()) host.cameraRig.beginFlight(route)
          result.success(route.isNotEmpty())
        }
        "stop" -> {
          host.cameraRig.stopFlight()
          result.success(null)
        }
        "capturePhoto" -> {
          host.captureStudioPhoto { outcome ->
            outcome.onSuccess { result.success(it) }
              .onFailure { result.error("capture_failed", it.message, null) }
          }
        }
        "exportVideo" -> {
          val exporter = host.mediaExporter
          if (exporter == null || exporter.isExporting) {
            result.error("busy", "Eksport band yoki tayyor emas", null)
            return@setMethodCallHandler
          }
          val args = call.arguments as? Map<*, *>
          if (!host.hasSwapChain || host.sample?.isLoading != false) {
            result.error("unavailable", "Sahna hali tayyor emas", null)
            return@setMethodCallHandler
          }
          val res = (args?.get("resolution") as? String) ?: "1080p"
          val duration = ((args?.get("duration") as? Number)?.toInt() ?: 8).coerceIn(3, 30)
          val (reqW, reqH) = when (res) {
            "4k" -> 3840 to 2160
            "2k" -> 2560 to 1440
            else -> 1920 to 1080
          }
          host.cameraRig.setPresentation(false)
          host.onApplyMotionQuality()
          host.cameraRig.stopFlight()
          val savedState = host.cameraRig.saveState()
          val tour = host.cameraRig.bookmarks?.tour().orEmpty()

          exporter.exportVideo(
            targetWidth = reqW,
            targetHeight = reqH,
            durationSeconds = duration,
            stepFrame = { frameIdx, totalFrames, encW, encH ->
              host.sample?.setExportTime(VisualizationVideoExportPolicy.timestampNs(frameIdx) / 1e9f)
              host.cameraRig.applyExportFrameCamera(
                frameIdx = frameIdx,
                totalFrames = totalFrames,
                encW = encW,
                encH = encH,
                savedYaw = savedState.yaw,
                tour = tour,
                exteriorEnvironment = host.exteriorEnvironment,
              )
              host.refreshExportReflection(encW, encH)
            },
            onProgress = { p ->
              if (!host.isDisposed) navigationChannel?.invokeMethod("exportProgress", p)
            },
            onCooling = { cooling ->
              if (!host.isDisposed) navigationChannel?.invokeMethod("exportCooling", cooling)
            },
            onComplete = { outcome ->
              if (!host.isDisposed) {
                host.cameraRig.restoreState(savedState)
                host.sample?.setExportTime(null)
                host.onRestoreViewportAfterExport()
              }
              outcome.onSuccess { result.success(it) }
                .onFailure { result.error("export_failed", it.message, null) }
            },
          )
        }
        "cancelExport" -> {
          host.mediaExporter?.cancelExport()
          result.success(null)
        }
        "setPresentation" -> {
          val enabled = call.arguments == true
          host.cameraRig.setPresentation(enabled)
          host.onApplyMotionQuality()
          if (enabled) host.onRequestRender()
          publishPresentation(host.cameraRig.presentationMode)
          result.success(host.cameraRig.presentationMode)
        }
        "setMoveMode" -> {
          host.touchController.moveMode = call.arguments == true
          host.touchController.resetPointers()
          result.success(host.touchController.moveMode)
        }
        "getModelTransform" -> {
          result.success(host.getModelTransform())
        }
        "setModelTransform" -> {
          val args = call.arguments as? Map<*, *>
          val x = (args?.get("x") as? Number)?.toFloat()?.takeIf { it.isFinite() } ?: 0f
          val y = (args?.get("y") as? Number)?.toFloat()?.takeIf { it.isFinite() } ?: 0f
          val z = (args?.get("z") as? Number)?.toFloat()?.takeIf { it.isFinite() } ?: 0f
          val rotY = (args?.get("rotY") as? Number)?.toFloat()?.takeIf { it.isFinite() } ?: 0f
          val persist = args?.get("persist") as? Boolean ?: true
          result.success(host.setModelTransform(x, y, z, rotY, persist))
        }
        "resetModelTransform" -> {
          result.success(host.resetModelTransform())
        }
        "snapModelToGround" -> {
          result.success(host.snapModelToGround())
        }
        "libraryGetState" -> {
          result.success(host.assetLibrary.getStateSnapshot())
        }
        "librarySetMode" -> {
          val args = call.arguments as? Map<*, *>
          val placeAssetId = args?.get("placeAssetId") as? String
          val multiStamp = args?.get("multiStamp") as? Boolean ?: false
          val browseMode = args?.get("browseMode") as? Boolean ?: false
          val moveSelected = args?.get("moveSelected") as? Boolean ?: false
          host.setActiveLibraryPlaceAsset(placeAssetId, multiStamp, browseMode, moveSelected)
          result.success(null)
        }
        "libraryPlaceAtCamera" -> {
          val assetId = call.arguments as? String
          val snap = assetId?.let { host.placeLibraryAssetAtCameraTarget(it) }
          host.onSettleAndRender(4)
          result.success(snap)
        }
        "libraryDropAt" -> {
          val args = call.arguments as? Map<*, *>
          val assetId = args?.get("assetId") as? String
          val nx = (args?.get("x") as? Number)?.toFloat()
          val ny = (args?.get("y") as? Number)?.toFloat()
          if (assetId != null && nx != null && ny != null && nx.isFinite() && ny.isFinite() && nx in 0f..1f && ny in 0f..1f) {
            host.dropLibraryAssetAt(assetId, nx, ny)
          }
          result.success(null)
        }
        "libraryPlaceBulkTest" -> {
          val args = call.arguments as? Map<*, *>
          val assetId = args?.get("assetId") as? String ?: "nordic_sofa"
          val count = (args?.get("count") as? Number)?.toInt() ?: 100
          val snap = host.placeLibraryBulkTest(assetId, count)
          host.onSettleAndRender(4)
          result.success(snap)
        }
        "libraryPlaceUniqueTest" -> {
          val count = (call.arguments as? Number)?.toInt() ?: 1000
          val snap = host.placeLibraryUniqueStressTest(count)
          host.onSettleAndRender(4)
          result.success(snap)
        }
        "libraryPlaceShowcase" -> {
          val snap = host.placeLibraryDiverseShowcase()
          host.onSettleAndRender(4)
          result.success(snap)
        }
        "librarySelect" -> {
          val snap = host.assetLibrary.selectInstance(call.arguments as? String)
          host.onRequestRender()
          result.success(snap)
        }
        "libraryUpdateTransform" -> {
          val args = call.arguments as? Map<*, *>
          val snap = host.assetLibrary.updateSelectedTransform(
            x = (args?.get("x") as? Number)?.toFloat(),
            y = (args?.get("y") as? Number)?.toFloat(),
            z = (args?.get("z") as? Number)?.toFloat(),
            rotYDeg = (args?.get("rotY") as? Number)?.toFloat(),
            scale = (args?.get("scale") as? Number)?.toFloat(),
            persist = args?.get("persist") as? Boolean ?: true,
          )
          host.onSettleAndRender(2)
          result.success(snap)
        }
        "libraryDuplicateSelected" -> {
          val snap = host.assetLibrary.duplicateSelected()
          host.onSettleAndRender(4)
          result.success(snap)
        }
        "libraryDeleteSelected" -> {
          val snap = host.assetLibrary.deleteSelected()
          host.onSettleAndRender(4)
          result.success(snap)
        }
        "libraryClearAll" -> {
          val snap = host.assetLibrary.clearAll()
          host.onSettleAndRender(4)
          result.success(snap)
        }
        "libraryImportFile" -> {
          val args = call.arguments as? Map<*, *>
          val path = args?.get("path") as? String
          val title = args?.get("title") as? String
          val category = args?.get("category") as? String
          val item = path?.let { host.assetLibrary.importUserAsset(it, title, category) }
          result.success(mapOf("imported" to item, "state" to host.assetLibrary.getStateSnapshot()))
        }
        "libraryDeleteUserAsset" -> {
          val id = call.arguments as? String
          val ok = id != null && host.assetLibrary.deleteUserAsset(id)
          host.onSettleAndRender(2)
          result.success(mapOf("deleted" to ok, "state" to host.assetLibrary.getStateSnapshot()))
        }
        else -> result.notImplemented()
      }
    }
  }

  fun publishNavigation(walk: Boolean, flying: Boolean) {
    navigationChannel?.invokeMethod("state", mapOf("walk" to walk, "flying" to flying))
  }

  fun publishMaterialSelection(selection: Map<String, Any>?) {
    materialChannel?.invokeMethod("selection", selection)
  }

  fun publishPresentation(enabled: Boolean) {
    navigationChannel?.invokeMethod("presentation", enabled)
  }

  fun publishModelTransform(transform: Map<String, Any>) {
    navigationChannel?.invokeMethod("modelTransform", transform)
  }

  fun publishLibraryState(state: Map<String, Any?>) {
    navigationChannel?.invokeMethod("libraryState", state)
  }

  fun dispose() {
    lightingChannel?.setMethodCallHandler(null)
    materialChannel?.setMethodCallHandler(null)
    navigationChannel?.setMethodCallHandler(null)
  }
}
