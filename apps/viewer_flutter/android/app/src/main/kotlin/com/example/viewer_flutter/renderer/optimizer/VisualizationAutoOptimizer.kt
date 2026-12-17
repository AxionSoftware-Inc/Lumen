package com.example.viewer_flutter.renderer.optimizer
import com.example.viewer_flutter.renderer.geometry.InteriorStreamingController

import com.example.viewer_flutter.renderer.geometry.GlbBinaryPacker
import android.content.Context
import android.util.Log
import com.example.viewer_flutter.renderer.materials.VisualizationTransmissionSanitizer
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.channels.FileChannel
import java.security.MessageDigest

/**
 * Smart multi-stage GLB auto-optimizer that runs once per imported or large model
 * off the UI thread and atomically caches the optimized `.opt.glb`, hardware-compressed
 * ETC2 `.ltex` mipmaps, and per-floor interior streaming chunks on disk:
 *   1. Cache hit check (<5ms mmap load on repeat opens)
 *   2. Interior Culling & Streaming Split (`BuildingStreamingSplitter`) for large multi-floor buildings
 *   3. Welded vertex floor slicing (`VisualizationFloorSlicer`)
 *   4. Static primitive batching + solid backface culling (`VisualizationGlbBatcher`)
 *   5. Repeated mesh deduplication / GPU instancing (`GlbMeshInstancer`)
 *   6. Transmission sanity + native ETC2 hardware texture compression (`GlbCompressedTexturePipeline`)
 */
internal object VisualizationAutoOptimizer {
  data class OptimizedModel(
    val buffer: ByteBuffer,
    val floorAnchors: Map<String, FloatArray>,
    val shellTexBindings: List<GlbCompressedTexturePipeline.BoundSlot> = emptyList(),
    val streamingChunks: List<InteriorStreamingController.FloorChunkMetadata> = emptyList(),
    val fromCache: Boolean,
    val preOptimized: Boolean,
  )

  private const val CACHE_VERSION = "opt_v13_atlas"
  private const val MAX_CACHE_BYTES = 320L * 1024L * 1024L

  fun optimize(
    context: Context,
    cacheIdentity: String,
    sourceBytes: ByteBuffer,
    isExterior: Boolean,
    enableStreamingSplit: Boolean = isExterior,
    onProgress: (stage: String, fraction: Float) -> Unit,
  ): OptimizedModel {
    val startNs = System.nanoTime()
    val cacheDir = File(context.cacheDir, "lumen_opt_cache").apply { mkdirs() }
    val key = sha1("$CACHE_VERSION|$isExterior|$enableStreamingSplit|$cacheIdentity")
    val cachedGlb = File(cacheDir, "$key.opt.glb")
    val cachedAnchors = File(cacheDir, "$key.anchors.json")
    val cachedTexMap = File(cacheDir, "$key.ltexmap.json")
    val cachedStreamMeta = File(cacheDir, "$key.stream.json")
    val streamDir = File(cacheDir, "stream_$key")

    if (cachedGlb.isFile && cachedGlb.length() >= 28L) {
      onProgress("Tezkor keshdan yuklanmoqda…", 0.35f)
      val mapped = runCatching {
        RandomAccessFile(cachedGlb, "r").use { raf ->
          raf.channel.map(FileChannel.MapMode.READ_ONLY, 0, raf.length())
        }
      }.getOrNull()
      if (mapped != null && isValidGlb(mapped)) {
        cachedGlb.setLastModified(System.currentTimeMillis())
        val anchors = readAnchors(cachedAnchors)
        val texBindings = readTexBindings(cachedTexMap)
        val streamChunks = readStreamChunks(cachedStreamMeta, streamDir)
        val compressedFiles = File(cacheDir, "tex")
        val atlasPagesAvailable = (texBindings + streamChunks.flatMap { it.texBindings })
          .filter { it.maxMipLevels != Int.MAX_VALUE }
          .all { File(compressedFiles, it.ltexFileName).length() >= 28L }
        if (atlasPagesAvailable) {
          onProgress("Sahna tayyorlanmoqda…", 0.90f)
          Log.i(
            "LumenSample",
            "AutoOptimizer cache hit ($key): ${cachedGlb.length() / 1024}KB (streamChunks=${streamChunks.size}, compressedTex=${texBindings.size})",
          )
          return OptimizedModel(
            buffer = mapped,
            floorAnchors = anchors,
            shellTexBindings = texBindings,
            streamingChunks = streamChunks,
            fromCache = true,
            preOptimized = true,
          )
        }
      }
    }

    onProgress("Model tahlil qilinmoqda…", 0.12f)
    // Stage 1: Extract interior furnishings into per-floor streaming chunks BEFORE floor slicing
    // so multi-floor architectural exterior models keep interior furniture off VRAM while outside.
    val split = if (enableStreamingSplit && sourceBytes.remaining() >= 512 * 1024) {
      onProgress("Interyer va tashqi qobiq ajratilmoqda…", 0.20f)
      runCatching { BuildingStreamingSplitter.splitBuildingIfBeneficial(sourceBytes) }.getOrElse { err ->
        Log.w("LumenSample", "AutoOptimizer streaming split skipped", err)
        BuildingStreamingSplitter.SplitResult(sourceBytes, emptyList(), 0, false)
      }
    } else {
      BuildingStreamingSplitter.SplitResult(sourceBytes, emptyList(), 0, false)
    }

    var current = split.shellBuffer
    val floorAnchors = mutableMapOf<String, FloatArray>()

    fun optimizeGeometryAndTextures(
      input: ByteBuffer,
      texMaxDim: Int,
      reportSubProgress: Boolean,
    ): Pair<ByteBuffer, List<GlbCompressedTexturePipeline.BoundSlot>> {
      var buf = input
      if (reportSubProgress) onProgress("Draw-call va uchburchaklar optimizatsiyasi…", 0.45f)
      val batched = runCatching {
        GlbDrawCallConsolidator.mergeByMaterialIfBeneficial(
          buf,
          maxDrawCalls = GlbDrawCallConsolidator.DEFAULT_MAX_DRAW_CALLS,
        )
      }.getOrElse { error ->
        Log.w("LumenSample", "AutoOptimizer draw-call/triangle optimization skipped", error)
        buf
      }
      val wasBatched = batched !== buf
      buf = batched

      if (!wasBatched) {
        if (reportSubProgress) onProgress("Takroriy obyektlar instancing qilinmoqda…", 0.60f)
        val instanced = runCatching {
          GlbMeshInstancer.instancingIfBeneficial(buf)
        }.getOrElse { error ->
          Log.w("LumenSample", "AutoOptimizer instancing skipped", error)
          GlbMeshInstancer.Result(buf, 0, 0, 0, false)
        }
        if (instanced.modified) {
          Log.i(
            "LumenSample",
            "Instanced GLB: ${instanced.originalMeshes} -> ${instanced.uniqueMeshes} unique meshes across ${instanced.totalMeshNodes} nodes",
          )
          buf = instanced.buffer
        }
      }

      if (!wasBatched) {
        buf = runCatching {
          VisualizationTransmissionSanitizer.sanitize(buf)
        }.getOrElse { error ->
          Log.w("LumenSample", "AutoOptimizer transmission sanitize skipped", error)
          buf
        }
      }

      if (reportSubProgress) onProgress("KTX2 / ETC2 GPU tekstura siqish…", 0.78f)
      val texRes = runCatching {
        GlbCompressedTexturePipeline.prepareCompressedTextures(context, buf, maxDimension = texMaxDim)
      }.getOrElse { error ->
        Log.w("LumenSample", "AutoOptimizer ETC2 compression skipped", error)
        GlbCompressedTexturePipeline.TexturePrepareResult(buf, emptyList(), 0, 0L)
      }
      buf = texRes.buffer

      buf = runCatching {
        GlbTextureOptimizer.optimizeStandaloneGlb(buf)
      }.getOrElse { error ->
        Log.w("LumenSample", "AutoOptimizer fallback texture downscale skipped", error)
        buf
      }
      return buf to texRes.bindings
    }

    val (optShell, shellBindings) = optimizeGeometryAndTextures(current, texMaxDim = 1024, reportSubProgress = true)
    current = optShell

    val finalChunks = mutableListOf<InteriorStreamingController.FloorChunkMetadata>()
    if (split.modified && split.floorChunks.isNotEmpty()) {
      onProgress("Qavat interyerlari oqimga tayyorlanmoqda…", 0.88f)
      streamDir.mkdirs()
      for (chunk in split.floorChunks) {
        val (optChunkBuf, chunkBindings) = optimizeGeometryAndTextures(
          chunk.buffer,
          texMaxDim = 1024,
          reportSubProgress = false,
        )
        val chunkFile = File(streamDir, chunk.glbFileName)
        writeBufferAtomically(chunkFile, optChunkBuf)
        finalChunks.add(
          InteriorStreamingController.FloorChunkMetadata(
            floorIndex = chunk.floorIndex,
            minY = chunk.minY,
            maxY = chunk.maxY,
            centerX = chunk.centerX,
            centerY = chunk.centerY,
            centerZ = chunk.centerZ,
            halfX = chunk.halfX,
            halfY = chunk.halfY,
            halfZ = chunk.halfZ,
            glbFile = chunkFile,
            texBindings = chunkBindings,
          ),
        )
      }
    }

    onProgress("Keshga saqlanmoqda…", 0.95f)
    val modified = current !== sourceBytes || shellBindings.isNotEmpty() || finalChunks.isNotEmpty()
    if (modified && sourceBytes.remaining() >= 64 * 1024) {
      runCatching {
        writeCacheAtomically(
          glbTarget = cachedGlb,
          anchorsTarget = cachedAnchors,
          texMapTarget = cachedTexMap,
          streamTarget = cachedStreamMeta,
          data = current,
          anchors = floorAnchors,
          bindings = shellBindings,
          chunks = finalChunks,
        )
        pruneCacheIfNeeded(cacheDir, keepFile = cachedGlb)
      }.onFailure { error ->
        Log.w("LumenSample", "AutoOptimizer cache write failed", error)
      }
    }

    val ms = (System.nanoTime() - startNs) / 1_000_000L
    Log.i(
      "LumenSample",
      "AutoOptimizer finished in ${ms}ms (src=${sourceBytes.remaining() / 1024}KB -> shell=${current.remaining() / 1024}KB, streamChunks=${finalChunks.size}, compressedSlots=${shellBindings.size})",
    )
    return OptimizedModel(
      buffer = ensureDirect(current),
      floorAnchors = floorAnchors,
      shellTexBindings = shellBindings,
      streamingChunks = finalChunks,
      fromCache = false,
      preOptimized = true,
    )
  }

  private fun ensureDirect(buf: ByteBuffer): ByteBuffer {
    if (buf.isDirect) return buf
    val dup = buf.duplicate()
    val direct = ByteBuffer.allocateDirect(dup.remaining()).order(ByteOrder.LITTLE_ENDIAN)
    direct.put(dup)
    direct.flip()
    return direct
  }

  private fun isValidGlb(buf: ByteBuffer): Boolean {
    if (buf.remaining() < 28) return false
    val le = buf.duplicate().order(ByteOrder.LITTLE_ENDIAN)
    return le.getInt(0) == GlbBinaryPacker.GLB_MAGIC && le.getInt(4) == 2
  }

  private fun writeBufferAtomically(target: File, data: ByteBuffer) {
    val tmp = File(target.parentFile, "${target.name}.tmp")
    val dup = data.duplicate()
    tmp.outputStream().use { out ->
      val chunk = ByteArray(64 * 1024)
      while (dup.hasRemaining()) {
        val n = minOf(chunk.size, dup.remaining())
        dup.get(chunk, 0, n)
        out.write(chunk, 0, n)
      }
    }
    if (target.exists()) target.delete()
    tmp.renameTo(target)
  }

  private fun writeCacheAtomically(
    glbTarget: File,
    anchorsTarget: File,
    texMapTarget: File,
    streamTarget: File,
    data: ByteBuffer,
    anchors: Map<String, FloatArray>,
    bindings: List<GlbCompressedTexturePipeline.BoundSlot>,
    chunks: List<InteriorStreamingController.FloorChunkMetadata>,
  ) {
    writeBufferAtomically(glbTarget, data)

    if (anchors.isNotEmpty()) {
      val root = JSONObject()
      for ((k, v) in anchors) {
        root.put(k, JSONArray().apply { for (f in v) put(f.toDouble()) })
      }
      val tmp = File(anchorsTarget.parentFile, "${anchorsTarget.name}.tmp")
      tmp.writeText(root.toString())
      if (anchorsTarget.exists()) anchorsTarget.delete()
      tmp.renameTo(anchorsTarget)
    }

    if (bindings.isNotEmpty()) {
      val tmp = File(texMapTarget.parentFile, "${texMapTarget.name}.tmp")
      tmp.writeText(GlbCompressedTexturePipeline.serializeBindings(bindings).toString())
      if (texMapTarget.exists()) texMapTarget.delete()
      tmp.renameTo(texMapTarget)
    }

    if (chunks.isNotEmpty()) {
      val arr = JSONArray()
      for (c in chunks) {
        arr.put(
          JSONObject()
            .put("f", c.floorIndex)
            .put("minY", c.minY.toDouble())
            .put("maxY", c.maxY.toDouble())
            .put("cx", c.centerX.toDouble())
            .put("cy", c.centerY.toDouble())
            .put("cz", c.centerZ.toDouble())
            .put("hx", c.halfX.toDouble())
            .put("hy", c.halfY.toDouble())
            .put("hz", c.halfZ.toDouble())
            .put("file", c.glbFile.name)
            .put("tex", GlbCompressedTexturePipeline.serializeBindings(c.texBindings)),
        )
      }
      val tmp = File(streamTarget.parentFile, "${streamTarget.name}.tmp")
      tmp.writeText(arr.toString())
      if (streamTarget.exists()) streamTarget.delete()
      tmp.renameTo(streamTarget)
    }
  }

  private fun readAnchors(file: File): Map<String, FloatArray> {
    if (!file.isFile) return emptyMap()
    return runCatching {
      val obj = JSONObject(file.readText())
      val out = mutableMapOf<String, FloatArray>()
      val keys = obj.keys()
      while (keys.hasNext()) {
        val k = keys.next()
        val arr = obj.optJSONArray(k) ?: continue
        out[k] = FloatArray(arr.length()) { arr.optDouble(it, 0.0).toFloat() }
      }
      out
    }.getOrDefault(emptyMap())
  }

  private fun readTexBindings(file: File): List<GlbCompressedTexturePipeline.BoundSlot> {
    if (!file.isFile) return emptyList()
    return runCatching {
      GlbCompressedTexturePipeline.deserializeBindings(JSONArray(file.readText()))
    }.getOrDefault(emptyList())
  }

  private fun readStreamChunks(
    file: File,
    streamDir: File,
  ): List<InteriorStreamingController.FloorChunkMetadata> {
    if (!file.isFile || !streamDir.isDirectory) return emptyList()
    return runCatching {
      val arr = JSONArray(file.readText())
      val out = ArrayList<InteriorStreamingController.FloorChunkMetadata>(arr.length())
      for (i in 0 until arr.length()) {
        val o = arr.optJSONObject(i) ?: continue
        val fName = o.optString("file")
        val fFile = File(streamDir, fName)
        if (!fFile.isFile) continue
        out.add(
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
      out
    }.getOrDefault(emptyList())
  }

  private fun pruneCacheIfNeeded(cacheDir: File, keepFile: File) {
    val files = cacheDir.listFiles()?.filter { it.isFile } ?: return
    var total = files.sumOf { it.length() }
    if (total <= MAX_CACHE_BYTES) return
    for (candidate in files.sortedBy { it.lastModified() }) {
      if (total <= MAX_CACHE_BYTES) break
      if (candidate == keepFile || candidate.nameWithoutExtension == keepFile.nameWithoutExtension) continue
      val len = candidate.length()
      if (candidate.delete()) total -= len
    }
  }

  private fun sha1(text: String): String =
    MessageDigest.getInstance("SHA-1")
      .digest(text.toByteArray(Charsets.UTF_8))
      .joinToString("") { "%02x".format(it) }
      .take(20)
}
