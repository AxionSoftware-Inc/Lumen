package com.example.viewer_flutter.renderer.viewport

import com.example.viewer_flutter.renderer.environment.VisualizationEnvironment
import com.example.viewer_flutter.renderer.environment.VisualizationWaterReflection
import com.example.viewer_flutter.renderer.export.VisualizationMediaExporter
import com.example.viewer_flutter.renderer.export.VisualizationVideoExportPolicy
import com.example.viewer_flutter.renderer.geometry.TexturedGltfAsset
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Handles `lumen/visualization_navigation/$platformViewId` MethodChannel calls
 * for walk mode, rooms, floors, bookmarks, photo/video export, presentation, and
 * root model transform controls.
 */
internal class NavigationChannelBridge(
  messenger: BinaryMessenger?,
  platformViewId: Int,
  private val host: Host,
) {
  interface Host {
    val isDisposed: Boolean
    val isExporting: Boolean
    val hasSwapChain: Boolean
    val sample: TexturedGltfAsset?
    val exteriorEnvironment: VisualizationEnvironment?
    val waterReflection: VisualizationWaterReflection?
    val mediaExporter: VisualizationMediaExporter?
    val cameraRig: VisualizationCameraRig
    val touchController: VisualizationViewportTouchController

    fun refreshExportReflection(width: Int, height: Int)
    fun onJoystickChanged(moving: Boolean)
    fun onSettleAndRender(frames: Int)
    fun onApplyMotionQuality()
    fun onRestoreViewportAfterExport()
    fun onRequestRender()
    fun getModelTransform(): Map<String, Any>
    fun setModelTransform(x: Float, y: Float, z: Float, rotYDeg: Float, persist: Boolean = true): Map<String, Any>
    fun resetModelTransform(): Map<String, Any>
    fun snapModelToGround(): Map<String, Any>
    fun captureStudioPhoto(onComplete: (Result<Map<String, Any>>) -> Unit)
  }

  private val channel: MethodChannel? = messenger?.let {
    MethodChannel(it, "lumen/visualization_navigation/$platformViewId")
  }

  init {
    channel?.setMethodCallHandler { call, result ->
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
              if (!host.isDisposed) channel.invokeMethod("exportProgress", p)
            },
            onCooling = { cooling ->
              if (!host.isDisposed) channel.invokeMethod("exportCooling", cooling)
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
        else -> result.notImplemented()
      }
    }
  }

  fun publishNavigation(walk: Boolean, flying: Boolean) {
    channel?.invokeMethod("state", mapOf("walk" to walk, "flying" to flying))
  }

  fun publishPresentation(enabled: Boolean) {
    channel?.invokeMethod("presentation", enabled)
  }

  fun publishModelTransform(transform: Map<String, Any>) {
    channel?.invokeMethod("modelTransform", transform)
  }

  fun dispose() {
    channel?.setMethodCallHandler(null)
  }
}
