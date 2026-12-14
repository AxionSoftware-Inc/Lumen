package com.example.viewer_flutter

import com.google.android.filament.Engine
import com.google.android.filament.IndirectLight
import com.google.android.filament.Texture
import com.google.android.filament.utils.HDRLoader
import com.google.android.filament.utils.IBLPrefilterContext
import java.nio.ByteBuffer

internal data class HdriEnvironment(
  val indirectLight: IndirectLight,
  val reflections: Texture,
  val skyboxCubemap: Texture,
)

/** Converts the bundled 360° HDRI into a skybox cubemap and a roughness-filtered reflection cubemap. */
internal fun loadUrbanLight(engine: Engine, source: ByteBuffer): HdriEnvironment {
  val panorama = checkNotNull(HDRLoader.createTexture(engine, source)) { "Urban HDRI could not be decoded" }
  val context = IBLPrefilterContext(engine)
  val convert = IBLPrefilterContext.EquirectangularToCubemap(context)
  var cube: Texture? = null
  try {
    cube = convert.run(panorama)
    val filter = IBLPrefilterContext.SpecularFilter(context)
    try {
      val reflections = filter.run(cube)
      try {
        val indirectLight = IndirectLight.Builder().reflections(reflections).intensity(52000f).build(engine)
        val skyboxCube = cube
        cube = null // Ownership transferred to caller
        return HdriEnvironment(indirectLight, reflections, skyboxCube)
      } catch (error: Exception) {
        engine.destroyTexture(reflections)
        throw error
      }
    } finally {
      filter.destroy()
    }
  } finally {
    convert.destroy()
    context.destroy()
    cube?.let(engine::destroyTexture)
    engine.destroyTexture(panorama)
  }
}
