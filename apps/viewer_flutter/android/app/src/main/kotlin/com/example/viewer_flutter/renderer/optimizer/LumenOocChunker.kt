package com.example.viewer_flutter.renderer.optimizer

import android.content.Context
import android.util.Log
import com.example.viewer_flutter.renderer.geometry.ExteriorHlodStreamingController
import com.example.viewer_flutter.renderer.geometry.InteriorStreamingController
import org.json.JSONObject
import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.channels.FileChannel

/**
 * Kotlin bridge to the C++ native Out-of-Core POSIX `mmap` chunker (`lumen_ooc.cpp`).
 *
 * For massive `.glb` files (>= [DEFAULT_OOC_THRESHOLD_BYTES], e.g. 300-600 MB+),
 * geometry parsing, floor streaming split, exterior XZ HLOD sector partitioning,
 * Hybrid Hardware Instancing, Garland-Heckbert QEM decimation, and Z-Fighting resolution
 * run 100% in native C++ memory via `mmap`, writing each `.opt.glb` chunk directly to disk
 * with zero JVM `FloatArray`/`JSONObject` heap pressure.
 */
internal object LumenOocChunker {
  private const val TAG = "LumenSample"
  const val DEFAULT_OOC_THRESHOLD_BYTES = 80L * 1024L * 1024L

  @JvmStatic
  private external fun nativeProcessOutOfCore(
    srcPath: String,
    shellOutPath: String,
    streamDir: String,
    manifestOutPath: String,
    isExterior: Boolean,
    enableStreamingSplit: Boolean,
  ): String?

  data class OocResult(
    val shellFile: File,
    val shellTexBindings: List<GlbCompressedTexturePipeline.BoundSlot>,
    val streamingChunks: List<InteriorStreamingController.FloorChunkMetadata>,
    val hlodSectors: List<ExteriorHlodStreamingController.HlodSectorMetadata>,
    val srcTris: Int,
    val outShellTris: Int,
  )

  fun runOutOfCoreIfEligible(
    context: Context,
    sourceFile: File?,
    cachedGlbTarget: File,
    streamDir: File,
    isExterior: Boolean,
    enableStreamingSplit: Boolean,
    onProgress: (stage: String, fraction: Float) -> Unit,
    thresholdBytes: Long = DEFAULT_OOC_THRESHOLD_BYTES,
  ): OocResult? {
    if (!LumenMeshOptimizer.isAvailable || sourceFile == null || !sourceFile.isFile) {
      return null
    }
    if (sourceFile.length() < thresholdBytes) {
      return null
    }

    streamDir.mkdirs()
    val manifestFile = File(streamDir, "ooc_manifest.json")
    val stageTmpShell = File(cachedGlbTarget.parentFile, "${cachedGlbTarget.name}.ooc.tmp")

    onProgress("Out-of-Core C++ mmap oqimi ishga tushirildi…", 0.22f)
    val startNs = System.nanoTime()
    val manifestJsonText = runCatching {
      nativeProcessOutOfCore(
        srcPath = sourceFile.absolutePath,
        shellOutPath = stageTmpShell.absolutePath,
        streamDir = streamDir.absolutePath,
        manifestOutPath = manifestFile.absolutePath,
        isExterior = isExterior,
        enableStreamingSplit = enableStreamingSplit,
      )
    }.onFailure { err ->
      Log.w(TAG, "Native OOC failed, falling back cleanly", err)
    }.getOrNull() ?: return null

    if (!stageTmpShell.isFile || stageTmpShell.length() < 28L) {
      stageTmpShell.delete()
      return null
    }

    val manifest = runCatching { JSONObject(manifestJsonText) }.getOrNull() ?: return null

    // Compress textures to hardware ETC2 `.ltex` one file at a time via mmap
    onProgress("KTX2 / ETC2 GPU teksturalar (mmap)…", 0.68f)
    val shellBindings = compressGlbFileInPlace(context, stageTmpShell, maxDim = 1024)
    if (cachedGlbTarget.exists()) cachedGlbTarget.delete()
    stageTmpShell.renameTo(cachedGlbTarget)

    val hlodList = mutableListOf<ExteriorHlodStreamingController.HlodSectorMetadata>()
    val hlodArr = manifest.optJSONArray("hlodSectors")
    if (hlodArr != null) {
      for (i in 0 until hlodArr.length()) {
        val o = hlodArr.optJSONObject(i) ?: continue
        val fName = o.optString("file")
        val fFile = File(streamDir, fName)
        if (!fFile.isFile) continue
        val bindings = compressGlbFileInPlace(context, fFile, maxDim = 1024)
        hlodList.add(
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
            texBindings = bindings,
          ),
        )
      }
    }

    onProgress("Interyer chunklari tayyorlanmoqda…", 0.85f)
    val floorList = mutableListOf<InteriorStreamingController.FloorChunkMetadata>()
    val floorArr = manifest.optJSONArray("interiorChunks")
    if (floorArr != null) {
      for (i in 0 until floorArr.length()) {
        val o = floorArr.optJSONObject(i) ?: continue
        val fName = o.optString("file")
        val fFile = File(streamDir, fName)
        if (!fFile.isFile) continue
        val bindings = compressGlbFileInPlace(context, fFile, maxDim = 1024)
        floorList.add(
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
            texBindings = bindings,
          ),
        )
      }
    }

    val ms = (System.nanoTime() - startNs) / 1_000_000L
    val srcTris = manifest.optInt("srcTris", 0)
    val outTris = manifest.optInt("outShellTris", 0)
    Log.i(
      TAG,
      "LumenOocChunker finished ${sourceFile.length() / (1024 * 1024)}MB in ${ms}ms " +
        "(tris=$srcTris -> shell=$outTris, hlod=${hlodList.size}, floors=${floorList.size})",
    )
    return OocResult(
      shellFile = cachedGlbTarget,
      shellTexBindings = shellBindings,
      streamingChunks = floorList,
      hlodSectors = hlodList,
      srcTris = srcTris,
      outShellTris = outTris,
    )
  }

  private fun compressGlbFileInPlace(
    context: Context,
    glbFile: File,
    maxDim: Int,
  ): List<GlbCompressedTexturePipeline.BoundSlot> {
    if (!glbFile.isFile || glbFile.length() < 28L) return emptyList()
    val mapped: ByteBuffer = runCatching {
      RandomAccessFile(glbFile, "r").use { raf ->
        raf.channel.map(FileChannel.MapMode.READ_ONLY, 0, raf.length()).order(ByteOrder.LITTLE_ENDIAN)
      }
    }.getOrNull() ?: return emptyList()

    val texRes = runCatching {
      GlbCompressedTexturePipeline.prepareCompressedTextures(context, mapped, maxDimension = maxDim)
    }.getOrElse {
      return emptyList()
    }
    val afterComp = if (texRes.buffer !== mapped && texRes.bindings.isNotEmpty()) {
      texRes.buffer
    } else {
      mapped
    }
    // Downscale any leftover uncompressed >1536px textures (e.g. 4K/8K normal maps) to <=1024px lossless PNG.
    val finalOut = runCatching {
      GlbTextureOptimizer.optimizeStandaloneGlb(afterComp)
    }.getOrDefault(afterComp)
    if (finalOut !== mapped) {
      VisualizationAutoOptimizer.writeBufferAtomically(glbFile, finalOut)
    }
    return texRes.bindings
  }
}
