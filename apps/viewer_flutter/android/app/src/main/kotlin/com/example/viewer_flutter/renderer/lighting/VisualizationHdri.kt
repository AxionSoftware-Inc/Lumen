package com.example.viewer_flutter.renderer.lighting

/**
 * Bundled HDR environment catalog.
 *
 * The source HDR panoramas are prefiltered into mobile-friendly KTX cubemaps:
 * one is used for the visible skybox and the other for reflections / IBL.
 */
internal data class VisualizationHdriPreset(
  val id: String,
  val title: String,
  val description: String,
  val skyboxAsset: String,
  val iblAsset: String,
)

internal object VisualizationHdriCatalog {
  const val PROCEDURAL_ID = "procedural"

  val presets: List<VisualizationHdriPreset> = listOf(
    VisualizationHdriPreset(
      id = "daylight_hdr",
      title = "Daylight HDRI",
      description = "Bulutli tabiiy kunduz",
      skyboxAsset = "envs/daylight/daylight_skybox.ktx",
      iblAsset = "envs/daylight/daylight_ibl.ktx",
    ),
    VisualizationHdriPreset(
      id = "studio_hdr",
      title = "Studio HDRI",
      description = "Neytral yumshoq yoritish",
      skyboxAsset = "envs/default/default_env_skybox.ktx",
      iblAsset = "envs/default/default_env_ibl.ktx",
    ),
  )

  fun find(id: String): VisualizationHdriPreset? = presets.firstOrNull { it.id == id }
}
