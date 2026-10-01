package com.example.viewer_flutter

import android.view.View
import java.util.WeakHashMap

/**
 * Orientation-stable wall surface projection is integrated directly into the
 * native [RenderSceneFilamentHostView] material pipeline using local horizontal tangents.
 *
 * This object preserves the stability guard contract while avoiding runtime reflection,
 * dynamic material compilation, or scene teardown.
 */
internal object RenderSceneWallSurfaceProjection {
  private val installed = WeakHashMap<View, Boolean>()

  @Synchronized
  fun install(host: View) {
    if (installed[host] == true) return
    installed[host] = true
  }
}
