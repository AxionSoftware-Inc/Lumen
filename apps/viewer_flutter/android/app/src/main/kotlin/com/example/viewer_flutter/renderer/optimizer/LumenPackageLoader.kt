package com.example.viewer_flutter.renderer.optimizer

import android.content.Context
import android.util.Log
import com.example.viewer_flutter.renderer.environment.GroundLevelDetector
import com.example.viewer_flutter.renderer.geometry.ExteriorHlodStreamingController
import com.example.viewer_flutter.renderer.geometry.InteriorStreamingController
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.nio.channels.FileChannel
import java.util.zip.ZipFile

/**
 * Zero-optimization instant loader for PC pre-baked `.lumenpkg` archives.
 *
 * Streams pre-decimated `shell.opt.glb`, chunk `.opt.glb` files, hardware ETC2 `.ltex` mipmaps,
 * and `manifest.json` from an uncompressed `.lumenpkg` package directly into `lumen_opt_cache`
 * using small 64 KB stack buffers (O(1) JVM RAM) so 50M+ triangle models open in ~1-2 seconds.
 */
internal object LumenPackageLoader {
  private const val TAG = "LumenSample"
  private const val STREAM_BUF_BYTES = 64 * 1024

  fun loadFromPackage(
    context: Context,
    pkgFile: File,
    cachedGlb: File,
    cachedAnchors: File,
    cachedTexMap: File,
    cachedStreamMeta: File,
    cachedHlodMeta: File,
    cachedLevelsMeta: File,
    streamDir: File,
    onProgress: (stage: String, fraction: Float) -> Unit,
  ): VisualizationAutoOptimizer.OptimizedModel? {
    if (!pkgFile.isFile || pkgFile.length() < 128L) return null
    val startNs = System.nanoTime()
    onProgress("Pre-bake paket (.lumenpkg) ochilmoqda…", 0.25f)

    return runCatching {
      ZipFile(pkgFile).use { zip ->
        val manifestEntry = zip.getEntry("manifest.json") ?: return null
        val manifestText = zip.getInputStream(manifestEntry).bufferedReader(Charsets.UTF_8).use { it.readText() }
        val manifest = JSONObject(manifestText)
        if (manifest.optString("format") != "lumenpkg") return null

        val texCacheDir = File(context.cacheDir, "lumen_opt_cache/tex").apply { mkdirs() }
        streamDir.mkdirs()

        val shellName = manifest.optString("shell", "shell.opt.glb")
        val shellEntry = zip.getEntry(shellName) ?: return null

        onProgress("Tayyor geometriya & ETC2 yuklanmoqda…", 0.55f)
        val buf = ByteArray(STREAM_BUF_BYTES)
        fun extractEntry(entryName: String, target: File, skipIfExists: Boolean = false) {
          if (skipIfExists && target.isFile && target.length() > 0L) return
          val e = zip.getEntry(entryName) ?: return
          val tmp = File(target.parentFile, "${target.name}.tmp")
          zip.getInputStream(e).use { input ->
            FileOutputStream(tmp).use { output ->
              while (true) {
                val n = input.read(buf)
                if (n <= 0) break
                output.write(buf, 0, n)
              }
              output.fd.sync()
            }
          }
          if (target.exists()) target.delete()
          tmp.renameTo(target)
        }

        // Extract shell GLB directly to cache
        extractEntry(shellName, cachedGlb)

        // Extract all pre-baked `.ltex` textures & chunk `.opt.glb` files cleanly
        val entries = zip.entries()
        while (entries.hasMoreElements()) {
          val entry = entries.nextElement()
          if (entry.isDirectory) continue
          val name = entry.name
          when {
            name.startsWith("tex/") && name.endsWith(".ltex") -> {
              val fName = name.substringAfterLast('/')
              if (fName.isNotBlank()) extractEntry(name, File(texCacheDir, fName), skipIfExists = true)
            }
            name.startsWith("chunks/") && name.endsWith(".glb") -> {
              val fName = name.substringAfterLast('/')
              if (fName.isNotBlank()) extractEntry(name, File(streamDir, fName), skipIfExists = false)
            }
          }
        }

        val shellBindings = GlbCompressedTexturePipeline.deserializeBindings(manifest.optJSONArray("shellTex"))

        val hlodSectors = mutableListOf<ExteriorHlodStreamingController.HlodSectorMetadata>()
        val hlodArr = manifest.optJSONArray("hlodSectors")
        if (hlodArr != null) {
          for (i in 0 until hlodArr.length()) {
            val o = hlodArr.optJSONObject(i) ?: continue
            val fName = o.optString("file")
            val fFile = File(streamDir, fName)
            if (!fFile.isFile) continue
            hlodSectors.add(
              ExteriorHlodStreamingController.HlodSectorMetadata(
                sectorId = o.optInt("s", i),
                centerX = o.optDouble("cx", 0.0).toFloat(),
                centerY = o.optDouble("cy", 0.0).toFloat(),
                centerZ = o.optDouble("cz", 0.0).toFloat(),
                halfX = o.optDouble("hx", 1.0).toFloat(),
                halfY = o.optDouble("hy", 1.0).toFloat(),
                halfZ = o.optDouble("hz", 1.0).toFloat(),
                switchInDist = o.optDouble("sw", 60.0).toFloat(),
                glbFile = fFile,
                texBindings = GlbCompressedTexturePipeline.deserializeBindings(o.optJSONArray("tex")),
              ),
            )
          }
        }

        val floorChunks = mutableListOf<InteriorStreamingController.FloorChunkMetadata>()
        val floorArr = manifest.optJSONArray("interiorChunks")
        if (floorArr != null) {
          for (i in 0 until floorArr.length()) {
            val o = floorArr.optJSONObject(i) ?: continue
            val fName = o.optString("file")
            val fFile = File(streamDir, fName)
            if (!fFile.isFile) continue
            floorChunks.add(
              InteriorStreamingController.FloorChunkMetadata(
                floorIndex = o.optInt("f", i),
                minY = o.optDouble("minY", 0.0).toFloat(),
                maxY = o.optDouble("maxY", 0.0).toFloat(),
                centerX = o.optDouble("cx", 0.0).toFloat(),
                centerY = o.optDouble("cy", 0.0).toFloat(),
                centerZ = o.optDouble("cz", 0.0).toFloat(),
                halfX = o.optDouble("hx", 1.0).toFloat(),
                halfY = o.optDouble("hy", 1.0).toFloat(),
                halfZ = o.optDouble("hz", 1.0).toFloat(),
                glbFile = fFile,
                texBindings = GlbCompressedTexturePipeline.deserializeBindings(o.optJSONArray("tex")),
              ),
            )
          }
        }

        val levels = GroundLevelDetector.parseLevelJsonArray(manifest.optJSONArray("levels"))

        VisualizationAutoOptimizer.writeMetadataOnlyAtomically(
          anchorsTarget = cachedAnchors,
          texMapTarget = cachedTexMap,
          streamTarget = cachedStreamMeta,
          hlodTarget = cachedHlodMeta,
          anchors = emptyMap(),
          bindings = shellBindings,
          chunks = floorChunks,
          hlodSectors = hlodSectors,
          levelsTarget = cachedLevelsMeta,
          levels = levels,
        )

        val mappedShell = RandomAccessFile(cachedGlb, "r").use { raf ->
          raf.channel.map(FileChannel.MapMode.READ_ONLY, 0, raf.length())
        }
        val ms = (System.nanoTime() - startNs) / 1_000_000L
        onProgress("Sahna tayyor!", 0.96f)
        Log.i(
          TAG,
          "LumenPackageLoader instant-opened ${pkgFile.name} in ${ms}ms " +
            "(shell=${cachedGlb.length() / 1024}KB, hlod=${hlodSectors.size}, floors=${floorChunks.size}, tex=${shellBindings.size}, levels=${levels.size})",
        )

        VisualizationAutoOptimizer.OptimizedModel(
          buffer = mappedShell,
          floorAnchors = emptyMap(),
          shellTexBindings = shellBindings,
          streamingChunks = floorChunks,
          hlodSectors = hlodSectors,
          levels = levels,
          fromCache = false,
          preOptimized = true,
        )
      }
    }.onFailure { err ->
      Log.w(TAG, "LumenPackageLoader failed for ${pkgFile.name}", err)
    }.getOrNull()
  }
}
