package com.example.viewer_flutter.renderer.viewport

import com.example.viewer_flutter.renderer.library.VisualizationAssetLibrary
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Handles `lumen/visualization_library/$platformViewId` MethodChannel calls
 * for spatial asset library placement, selection, transform, stress tests, and user imports.
 */
internal class LibraryChannelBridge(
  messenger: BinaryMessenger?,
  platformViewId: Int,
  private val host: Host,
) {
  interface Host {
    val isDisposed: Boolean
    val isExporting: Boolean
    val assetLibrary: VisualizationAssetLibrary

    fun onSettleAndRender(frames: Int)
    fun onRequestRender()
    fun setActiveLibraryPlaceAsset(assetId: String?, multiStamp: Boolean, browseMode: Boolean, moveSelected: Boolean)
    fun placeLibraryAssetAtCameraTarget(assetId: String): Map<String, Any?>?
    fun dropLibraryAssetAt(assetId: String, nx: Float, ny: Float)
    fun placeLibraryBulkTest(assetId: String, count: Int): Map<String, Any?>?
    fun placeLibraryUniqueStressTest(count: Int): Map<String, Any?>
    fun placeLibraryDiverseShowcase(): Map<String, Any?>
  }

  private val channel: MethodChannel? = messenger?.let {
    MethodChannel(it, "lumen/visualization_library/$platformViewId")
  }

  init {
    channel?.setMethodCallHandler { call, result ->
      if (host.isDisposed) {
        result.success(null)
        return@setMethodCallHandler
      }
      if (host.isExporting) {
        result.error("busy", "Video eksport ketmoqda", null)
        return@setMethodCallHandler
      }
      when (call.method) {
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

  fun publishLibraryState(state: Map<String, Any?>) {
    channel?.invokeMethod("libraryState", state)
  }

  fun dispose() {
    channel?.setMethodCallHandler(null)
  }
}
