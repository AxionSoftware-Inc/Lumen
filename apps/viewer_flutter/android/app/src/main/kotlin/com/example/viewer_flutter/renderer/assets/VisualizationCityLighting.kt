package com.example.viewer_flutter

import com.google.android.filament.Engine
import com.google.android.filament.IndirectLight
import com.google.android.filament.Texture
import com.google.android.filament.utils.HDRLoader
import com.google.android.filament.utils.IBLPrefilterContext
import java.nio.ByteBuffer

/** Converts the bundled urban HDRI into a roughness-filtered reflection cubemap. */
internal fun loadUrbanLight(engine: Engine, source: ByteBuffer): Pair<IndirectLight, Texture> {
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
        return IndirectLight.Builder().reflections(reflections).intensity(52000f).build(engine) to reflections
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
