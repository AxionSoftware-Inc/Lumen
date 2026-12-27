package com.example.viewer_flutter.renderer.viewport

import io.flutter.plugin.common.BinaryMessenger

/**
 * Coordinates the four focused viewport MethodChannel bridges without exposing
 * a monolithic Host interface to [VisualizationSampleView].
 */
internal class VisualizationChannelBridge(
  messenger: BinaryMessenger?,
  platformViewId: Int,
  lightingHost: LightingChannelBridge.Host,
  materialHost: MaterialChannelBridge.Host,
  navigationHost: NavigationChannelBridge.Host,
  libraryHost: LibraryChannelBridge.Host,
) {
  private val lightingBridge = LightingChannelBridge(messenger, lightingHost)
  private val materialBridge = MaterialChannelBridge(messenger, platformViewId, materialHost)
  private val navigationBridge = NavigationChannelBridge(messenger, platformViewId, navigationHost)
  private val libraryBridge = LibraryChannelBridge(messenger, platformViewId, libraryHost)

  fun publishNavigation(walk: Boolean, flying: Boolean) {
    navigationBridge.publishNavigation(walk, flying)
  }

  fun publishMaterialSelection(selection: Map<String, Any>?) {
    materialBridge.publishMaterialSelection(selection)
  }

  fun publishPresentation(enabled: Boolean) {
    navigationBridge.publishPresentation(enabled)
  }

  fun publishModelTransform(transform: Map<String, Any>) {
    navigationBridge.publishModelTransform(transform)
  }

  fun publishLibraryState(state: Map<String, Any?>) {
    libraryBridge.publishLibraryState(state)
  }

  fun publishInteriorLightsState(state: Map<String, Any?>) {
    lightingBridge.publishInteriorLightsState(state)
  }

  fun dispose() {
    lightingBridge.dispose()
    materialBridge.dispose()
    navigationBridge.dispose()
    libraryBridge.dispose()
  }
}
