package com.example.viewer_flutter.renderer.viewport

import com.example.viewer_flutter.renderer.materials.MaterialFinish
import com.example.viewer_flutter.renderer.materials.ViewportMaterial
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Handles `lumen/visualization_materials/$platformViewId` MethodChannel calls
 * for catalog queries, material picking mode, apply, and drag-and-drop.
 */
internal class MaterialChannelBridge(
  messenger: BinaryMessenger?,
  platformViewId: Int,
  private val host: Host,
) {
  interface Host {
    val isDisposed: Boolean
    val isExporting: Boolean
    val viewportWidth: Int
    val viewportHeight: Int
    val touchController: VisualizationViewportTouchController

    fun applyMaterialChange(id: Int, preset: String?, finish: MaterialFinish? = null): Map<String, Any>?
    fun previewMaterialChange(id: Int, preset: String?): Map<String, Any>?
    fun cancelMaterialPreview()
    fun createCustomMaterial(
      name: String,
      swatch: Int,
      metallic: Float,
      roughness: Float,
      reflectance: Float,
      clearCoat: Float,
      emission: Float,
      pattern: Float,
      profile: Float,
      variation: Float,
      wear: Float,
      dirt: Float,
    ): Map<String, Any>?
  }

  private val channel: MethodChannel? = messenger?.let {
    MethodChannel(it, "lumen/visualization_materials/$platformViewId")
  }

  init {
    channel?.setMethodCallHandler { call, result ->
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
        "create" -> {
          val name = call.argument<String>("name")
          val swatch = call.argument<Number>("swatch")?.toInt()
          val metallic = call.argument<Number>("metallic")?.toFloat()
          val roughness = call.argument<Number>("roughness")?.toFloat()
          val reflectance = call.argument<Number>("reflectance")?.toFloat()
          val clearCoat = call.argument<Number>("clearCoat")?.toFloat()
          val emission = call.argument<Number>("emission")?.toFloat()
          if (name == null || swatch == null || metallic == null || roughness == null ||
            reflectance == null || clearCoat == null || emission == null
          ) {
            result.success(null)
          } else {
            result.success(host.createCustomMaterial(
              name, swatch, metallic, roughness, reflectance, clearCoat, emission,
              call.argument<Number>("pattern")?.toFloat() ?: 0f,
              call.argument<Number>("profile")?.toFloat() ?: 0f,
              call.argument<Number>("variation")?.toFloat() ?: 0.5f,
              call.argument<Number>("wear")?.toFloat() ?: 0.18f,
              call.argument<Number>("dirt")?.toFloat() ?: 0.12f,
            ))
          }
        }
        "apply" -> {
          val id = call.argument<Int>("material")
          val settings = call.argument<Map<String, Number>>("finish")?.let {
            MaterialFinish.from(it["scale"], it["relief"], it["roughness"], it["wear"], it["dirt"])
          }
          result.success(id?.let { host.applyMaterialChange(it, call.argument<String>("preset"), settings) })
        }
        "cancelPreview" -> {
          host.cancelMaterialPreview()
          result.success(null)
        }
        "preview" -> {
          val preset = call.argument<String>("preset")
          val x = call.argument<Double>("x")
          val y = call.argument<Double>("y")
          if (preset == null || x == null || y == null || !host.touchController.canDropMaterialPick() ||
            x < 0 || x >= 1 || y < 0 || y >= 1 || !x.isFinite() || !y.isFinite()
          ) {
            host.cancelMaterialPreview()
            result.success(null)
          } else {
            host.touchController.pickMaterial(
              (x * host.viewportWidth).toInt(),
              (y * host.viewportHeight).toInt(),
              cancelled = { result.success(null) },
            ) { selection ->
              val id = selection?.get("id") as? Int
              result.success(id?.let { host.previewMaterialChange(it, preset) }
                ?: run { host.cancelMaterialPreview(); null })
            }
          }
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

  fun publishMaterialSelection(selection: Map<String, Any>?) {
    channel?.invokeMethod("selection", selection)
  }

  fun dispose() {
    channel?.setMethodCallHandler(null)
  }
}
