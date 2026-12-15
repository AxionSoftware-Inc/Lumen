package com.example.viewer_flutter.renderer.export

import android.os.PowerManager

internal object VisualizationVideoExportPolicy {
  const val FPS = 30
  const val MAX_PENDING_FRAMES = 4
  const val MAX_COOLING_MS = 90_000L

  fun timestampNs(frame: Int): Long = frame * 1_000_000_000L / FPS

  fun cadenceMs(width: Int, hardware: Boolean, thermalStatus: Int): Long {
    val coolCadence = when {
      !hardware || width >= 3840 -> 125L
      width >= 2560 -> 83L
      else -> 62L
    }
    return when (thermalStatus) {
      PowerManager.THERMAL_STATUS_NONE -> coolCadence
      PowerManager.THERMAL_STATUS_LIGHT -> coolCadence * 3 / 2
      else -> coolCadence * 2
    }
  }

  fun shouldPause(thermalStatus: Int) =
    thermalStatus >= PowerManager.THERMAL_STATUS_SEVERE

  fun shouldAbort(thermalStatus: Int) =
    thermalStatus >= PowerManager.THERMAL_STATUS_CRITICAL
}
