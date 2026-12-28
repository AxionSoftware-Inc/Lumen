package com.example.viewer_flutter.renderer.viewport

import com.example.viewer_flutter.renderer.environment.VisualizationEnvironment
import com.example.viewer_flutter.renderer.environment.VisualizationWaterReflection
import com.example.viewer_flutter.renderer.environment.WindController
import com.example.viewer_flutter.renderer.lighting.SceneLightingDirector
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Handles `lumen/visualization_lighting` MethodChannel calls for sun/sky,
 * environment, wind, foliage, clay render, pan mode, and orbit preferences.
 */
internal class LightingChannelBridge(
  messenger: BinaryMessenger?,
  private val host: Host,
) {
  interface Host {
    val isDisposed: Boolean
    val isExporting: Boolean
    val lightingDirector: SceneLightingDirector
    val exteriorEnvironment: VisualizationEnvironment?
    val waterReflection: VisualizationWaterReflection?
    val windController: WindController
    val cameraRig: VisualizationCameraRig
    val touchController: VisualizationViewportTouchController

    fun onClayToggled(enabled: Boolean)
    fun onSettleAndRender(frames: Int)
    fun onRequestRender()
    fun setHdri(id: String): Boolean
    fun setBackgroundCityEnabled(enabled: Boolean)
    fun configureBackgroundCity(heightScale: Float, roadsEnabled: Boolean, streetLightIntensity: Float)
    fun setLightPlaceMode(category: String?, browseMode: Boolean)
    fun addInteriorLightAtCamera(category: String): Map<String, Any?>
    fun setLandscapeZoneMode(mode: String?, width: Float?, grassDensity: Float?, treeDensity: Float?)
    fun clearLandscapeZone()
  }

  private val channel: MethodChannel? = messenger?.let {
    MethodChannel(it, "lumen/visualization_lighting")
  }

  init {
    channel?.setMethodCallHandler { call, result ->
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
          val hdri = args?.get("hdri") as? String ?: "procedural"
          host.setHdri(hdri)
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
        "setLandscapeZoneMode" -> {
          val args = call.arguments as? Map<*, *>
          host.touchController.landscapePathMode = args?.get("enabled") as? Boolean ?: false
          host.exteriorEnvironment?.setLandscapeZoneMode(
            mode = args?.get("mode") as? String,
            width = (args?.get("width") as? Number)?.toFloat(),
            grassDensity = (args?.get("grassDensity") as? Number)?.toFloat(),
            treeDensity = (args?.get("treeDensity") as? Number)?.toFloat(),
          )
          host.onRequestRender()
          result.success(null)
        }
        "clearLandscapeZone" -> {
          host.touchController.landscapePathMode = false
          host.exteriorEnvironment?.clearLandscapeZone()
          host.onRequestRender()
          result.success(null)
        }
        "getInteriorLights" -> {
          result.success(host.lightingDirector.artificialLights.getSnapshot())
        }
        "setInteriorLightsMode" -> {
          val mode = (call.arguments as? String) ?: "auto"
          val snap = host.lightingDirector.artificialLights.setMode(mode)
          host.onSettleAndRender(4)
          result.success(snap)
        }
        "setInteriorLightPlaceMode" -> {
          val args = call.arguments as? Map<*, *>
          val category = args?.get("category") as? String
          val browseMode = args?.get("browseMode") as? Boolean ?: false
          host.setLightPlaceMode(category, browseMode)
          result.success(host.lightingDirector.artificialLights.getSnapshot())
        }
        "addInteriorLightAtCamera" -> {
          val args = call.arguments as? Map<*, *>
          val category = (args?.get("category") as? String) ?: "downlight"
          val snap = host.addInteriorLightAtCamera(category)
          host.onSettleAndRender(4)
          result.success(snap)
        }
        "selectInteriorLight" -> {
          val id = call.arguments as? String
          val snap = host.lightingDirector.artificialLights.selectLight(id)
          host.onRequestRender()
          result.success(snap)
        }
        "updateInteriorLight" -> {
          val args = call.arguments as? Map<*, *>
          val id = args?.get("id") as? String
          if (id.isNullOrBlank()) {
            result.success(host.lightingDirector.artificialLights.getSnapshot())
          } else {
            val snap = host.lightingDirector.artificialLights.updateLight(
              id = id,
              enabled = args["enabled"] as? Boolean,
              castShadows = args["castShadows"] as? Boolean,
              intensity = (args["intensity"] as? Number)?.toFloat(),
              kelvin = (args["kelvin"] as? Number)?.toInt(),
              outerConeDeg = (args["outerConeDeg"] as? Number)?.toFloat(),
              dx = (args["dx"] as? Number)?.toFloat(),
              dy = (args["dy"] as? Number)?.toFloat(),
              dz = (args["dz"] as? Number)?.toFloat(),
              px = (args["px"] as? Number)?.toFloat(),
              py = (args["py"] as? Number)?.toFloat(),
              pz = (args["pz"] as? Number)?.toFloat(),
              category = args["category"] as? String,
            )
            host.onSettleAndRender(3)
            result.success(snap)
          }
        }
        "updateInteriorLightCategory" -> {
          val args = call.arguments as? Map<*, *>
          val category = args?.get("category") as? String
          if (category.isNullOrBlank()) {
            result.success(host.lightingDirector.artificialLights.getSnapshot())
          } else {
            val snap = host.lightingDirector.artificialLights.updateCategory(
              category = category,
              enabled = args["enabled"] as? Boolean,
              intensity = (args["intensity"] as? Number)?.toFloat(),
              kelvin = (args["kelvin"] as? Number)?.toInt(),
            )
            host.onSettleAndRender(3)
            result.success(snap)
          }
        }
        "duplicateInteriorLight" -> {
          val id = call.arguments as? String
          val snap = if (id.isNullOrBlank()) host.lightingDirector.artificialLights.getSnapshot()
          else host.lightingDirector.artificialLights.duplicateLight(id)
          host.onSettleAndRender(4)
          result.success(snap)
        }
        "deleteInteriorLight" -> {
          val id = call.arguments as? String
          val snap = if (id.isNullOrBlank()) host.lightingDirector.artificialLights.getSnapshot()
          else host.lightingDirector.artificialLights.deleteLight(id)
          host.onSettleAndRender(4)
          result.success(snap)
        }
        "clearUserInteriorLights" -> {
          val snap = host.lightingDirector.artificialLights.clearUserLights()
          host.onSettleAndRender(4)
          result.success(snap)
        }
        else -> result.notImplemented()
      }
    }
  }

  fun publishInteriorLightsState(state: Map<String, Any?>) {
    channel?.invokeMethod("interiorLightsState", state)
  }

  fun dispose() {
    channel?.setMethodCallHandler(null)
  }
}
