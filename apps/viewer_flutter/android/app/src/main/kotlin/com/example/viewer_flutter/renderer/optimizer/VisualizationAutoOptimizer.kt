package com.example.viewer_flutter.renderer.optimizer
import com.example.viewer_flutter.renderer.binary.GlbBinaryPacker
import com.example.viewer_flutter.renderer.contracts.BoundSlot
import com.example.viewer_flutter.renderer.contracts.FloorChunkMetadata
import com.example.viewer_flutter.renderer.contracts.HlodSectorMetadata
import com.example.viewer_flutter.renderer.contracts.InteriorLightSpec
import com.example.viewer_flutter.renderer.environment.GroundLevelDetector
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
import java.util.concurrent.Callable
import java.util.concurrent.Executors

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
    val shellTexBindings: List<BoundSlot> = emptyList(),
    val streamingChunks: List<FloorChunkMetadata> = emptyList(),
    val hlodSectors: List<HlodSectorMetadata> = emptyList(),
    val levels: List<GroundLevelDetector.LevelDatum> = emptyList(),
    val lights: List<InteriorLightSpec> = emptyList(),
    val fromCache: Boolean,
    val preOptimized: Boolean,
  )

  private const val CACHE_VERSION = "opt_v35_shadows"
  private const val MAX_CACHE_BYTES = 320L * 1024L * 1024L

  fun optimizeFromFile(
    context: Context,
    cacheIdentity: String,
    sourceFile: File?,
    openSourceBytes: () -> ByteBuffer,
    isExterior: Boolean,
    enableStreamingSplit: Boolean = isExterior,
    onProgress: (stage: String, fraction: Float) -> Unit,
  ): OptimizedModel {
    val cacheDir = File(context.cacheDir, "lumen_opt_cache").apply { mkdirs() }
    val key = sha1("$CACHE_VERSION|$isExterior|$enableStreamingSplit|$cacheIdentity")
    val cachedGlb = File(cacheDir, "$key.opt.glb")
    val cachedAnchors = File(cacheDir, "$key.anchors.json")
    val cachedTexMap = File(cacheDir, "$key.ltexmap.json")
    val cachedStreamMeta = File(cacheDir, "$key.stream.json")
    val cachedHlodMeta = File(cacheDir, "$key.hlod.json")
    val cachedLevelsMeta = File(cacheDir, "$key.levels.json")
    val cachedLightsMeta = File(cacheDir, "$key.lights.json")
    val streamDir = File(cacheDir, "stream_$key")

    // Fast path 1: Already cached in `lumen_opt_cache` (<10ms mmap)
    readFromCache(cachedGlb, cachedAnchors, cachedTexMap, cachedStreamMeta, cachedHlodMeta, cachedLevelsMeta, cachedLightsMeta, streamDir, key, onProgress)
      ?.let { return it }

    // Fast path 2: Pre-baked `.lumenpkg` PC package (no optimization, ~1-2s extract & mmap)
    if (sourceFile != null && sourceFile.isFile &&
      sourceFile.name.endsWith(".lumenpkg", ignoreCase = true)
    ) {
      LumenPackageLoader.loadFromPackage(
        context = context,
        pkgFile = sourceFile,
        cachedGlb = cachedGlb,
        cachedAnchors = cachedAnchors,
        cachedTexMap = cachedTexMap,
        cachedStreamMeta = cachedStreamMeta,
        cachedHlodMeta = cachedHlodMeta,
        cachedLevelsMeta = cachedLevelsMeta,
        cachedLightsMeta = cachedLightsMeta,
        streamDir = streamDir,
        onProgress = onProgress,
      )?.let { loaded ->
        pruneCacheIfNeeded(cacheDir, keepFile = cachedGlb)
        return loaded
      }
    }

    // Fast path 3: Massive raw `.glb` (>= 80 MB) -> Native C++ Out-of-Core POSIX mmap chunker
    if (sourceFile != null && sourceFile.isFile &&
      sourceFile.length() >= LumenOocChunker.DEFAULT_OOC_THRESHOLD_BYTES
    ) {
      val oocLights = InteriorLightExtractor.extractFromGlbFile(sourceFile)
      LumenOocChunker.runOutOfCoreIfEligible(
        context = context,
        sourceFile = sourceFile,
        cachedGlbTarget = cachedGlb,
        streamDir = streamDir,
        isExterior = isExterior,
        enableStreamingSplit = enableStreamingSplit,
        onProgress = onProgress,
      )?.let { ooc ->
        writeMetadataOnlyAtomically(
          anchorsTarget = cachedAnchors,
          texMapTarget = cachedTexMap,
          streamTarget = cachedStreamMeta,
          hlodTarget = cachedHlodMeta,
          anchors = emptyMap(),
          bindings = ooc.shellTexBindings,
          chunks = ooc.streamingChunks,
          hlodSectors = ooc.hlodSectors,
          lightsTarget = cachedLightsMeta,
          lights = oocLights,
        )
        pruneCacheIfNeeded(cacheDir, keepFile = cachedGlb)
        val mappedShell = RandomAccessFile(cachedGlb, "r").use { raf ->
          raf.channel.map(FileChannel.MapMode.READ_ONLY, 0, raf.length())
        }
        return OptimizedModel(
          buffer = mappedShell,
          floorAnchors = emptyMap(),
          shellTexBindings = ooc.shellTexBindings,
          streamingChunks = ooc.streamingChunks,
          hlodSectors = ooc.hlodSectors,
          lights = oocLights,
          fromCache = false,
          preOptimized = true,
        )
      }
    }

    return optimize(
      context = context,
      cacheIdentity = cacheIdentity,
      sourceBytes = openSourceBytes(),
      isExterior = isExterior,
      enableStreamingSplit = enableStreamingSplit,
      onProgress = onProgress,
    )
  }

  private fun readFromCache(
    cachedGlb: File,
    cachedAnchors: File,
    cachedTexMap: File,
    cachedStreamMeta: File,
    cachedHlodMeta: File,
    cachedLevelsMeta: File,
    cachedLightsMeta: File,
    streamDir: File,
    key: String,
    onProgress: (stage: String, fraction: Float) -> Unit,
  ): OptimizedModel? {
    if (!cachedGlb.isFile || cachedGlb.length() < 28L) return null
    onProgress("Tezkor keshdan yuklanmoqda…", 0.35f)
    val mapped = runCatching {
      RandomAccessFile(cachedGlb, "r").use { raf ->
        raf.channel.map(FileChannel.MapMode.READ_ONLY, 0, raf.length())
      }
    }.getOrNull() ?: return null
    if (!isValidGlb(mapped)) return null
    cachedGlb.setLastModified(System.currentTimeMillis())
    val anchors = readAnchors(cachedAnchors)
    val texBindings = readTexBindings(cachedTexMap)
    val streamChunks = readStreamChunks(cachedStreamMeta, streamDir)
    val hlodSectors = readHlodSectors(cachedHlodMeta, streamDir)
    val levels = readLevels(cachedLevelsMeta)
    val lights = readLights(cachedLightsMeta)
    val texCacheDir = File(cachedGlb.parentFile, "tex")
    val atlasPagesAvailable = (texBindings + streamChunks.flatMap { it.texBindings } + hlodSectors.flatMap { it.texBindings })
      .filter { it.maxMipLevels != Int.MAX_VALUE }
      .all { File(texCacheDir, it.ltexFileName).length() >= 28L }
    if (!atlasPagesAvailable) return null
    onProgress("Sahna tayyorlanmoqda…", 0.90f)
    Log.i(
      "LumenSample",
      "AutoOptimizer cache hit ($key): ${cachedGlb.length() / 1024}KB (streamChunks=${streamChunks.size}, hlodSectors=${hlodSectors.size}, compressedTex=${texBindings.size}, levels=${levels.size}, lights=${lights.size})",
    )
    return OptimizedModel(
      buffer = mapped,
      floorAnchors = anchors,
      shellTexBindings = texBindings,
      streamingChunks = streamChunks,
      hlodSectors = hlodSectors,
      levels = levels,
      lights = lights,
      fromCache = true,
      preOptimized = true,
    )
  }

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
    val cachedHlodMeta = File(cacheDir, "$key.hlod.json")
    val cachedLevelsMeta = File(cacheDir, "$key.levels.json")
    val cachedLightsMeta = File(cacheDir, "$key.lights.json")
    val streamDir = File(cacheDir, "stream_$key")

    readFromCache(cachedGlb, cachedAnchors, cachedTexMap, cachedStreamMeta, cachedHlodMeta, cachedLevelsMeta, cachedLightsMeta, streamDir, key, onProgress)
      ?.let { return it }

    val sourceLevels = runCatching { GroundLevelDetector.readGlbLevels(sourceBytes) }.getOrDefault(emptyList())
    val sourceLights = runCatching { InteriorLightExtractor.extractFromGlb(sourceBytes) }.getOrDefault(emptyList())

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

    // Stage 2: Spatial Exterior HLOD + LOD1 Proxy generation for large exterior shells
    val hlod = if (enableStreamingSplit && current.remaining() >= 256 * 1024) {
      onProgress("Tashqi HLOD sektorlari qurilmoqda…", 0.30f)
      runCatching { ExteriorHlodBuilder.buildIfBeneficial(current) }.getOrElse { err ->
        Log.w("LumenSample", "AutoOptimizer exterior HLOD skipped", err)
        ExteriorHlodBuilder.HlodBuildResult(current, emptyList(), false)
      }
    } else {
      ExteriorHlodBuilder.HlodBuildResult(current, emptyList(), false)
    }
    current = hlod.shellBuffer
    val floorAnchors = mutableMapOf<String, FloatArray>()

    fun optimizeGeometryAndTextures(
      input: ByteBuffer,
      texMaxDim: Int,
      reportSubProgress: Boolean,
      runConsolidator: Boolean = true,
    ): Pair<ByteBuffer, List<BoundSlot>> {
      var buf = input
      var wasBatched = false
      if (runConsolidator) {
        if (reportSubProgress) onProgress("Draw-call, instancing va uchburchaklar optimizatsiyasi…", 0.45f)
        val batched = runCatching {
          GlbDrawCallConsolidator.mergeByMaterialIfBeneficial(
            buf,
            maxDrawCalls = GlbDrawCallConsolidator.DEFAULT_MAX_DRAW_CALLS,
          )
        }.getOrElse { error ->
          Log.w("LumenSample", "AutoOptimizer draw-call/triangle optimization skipped", error)
          buf
        }
        wasBatched = batched !== buf
        buf = batched
      }

      if (!wasBatched && runConsolidator) {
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

      if (!wasBatched && runConsolidator) {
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

    // Shell already has consolidated baseGlobal + per-sector LOD1 proxies when HLOD triggered
    val (optShell, shellBindings) = optimizeGeometryAndTextures(
      input = current,
      texMaxDim = 1024,
      reportSubProgress = true,
      runConsolidator = !hlod.modified,
    )
    current = optShell

    val finalHlodSectors = mutableListOf<HlodSectorMetadata>()
    if (hlod.modified && hlod.sectors.isNotEmpty()) {
      onProgress("HLOD LOD0 sektorlari parallel tayyorlanmoqda…", 0.84f)
      streamDir.mkdirs()
      finalHlodSectors.addAll(
        parallelMapOrdered(hlod.sectors) { sector ->
          val (optSectorBuf, sectorBindings) = optimizeGeometryAndTextures(
            input = sector.rawLod0Buffer,
            texMaxDim = 1024,
            reportSubProgress = false,
            runConsolidator = true,
          )
          val sectorFile = File(streamDir, sector.glbFileName)
          writeBufferAtomically(sectorFile, optSectorBuf)
          HlodSectorMetadata(
            sectorId = sector.sectorId,
            centerX = sector.centerX,
            centerY = sector.centerY,
            centerZ = sector.centerZ,
            halfX = sector.halfX,
            halfY = sector.halfY,
            halfZ = sector.halfZ,
            switchInDist = sector.switchInDist,
            glbFile = sectorFile,
            texBindings = sectorBindings,
          )
        },
      )
    }

    val finalChunks = mutableListOf<FloorChunkMetadata>()
    if (split.modified && split.floorChunks.isNotEmpty()) {
      onProgress("Qavat interyerlari parallel tayyorlanmoqda…", 0.90f)
      streamDir.mkdirs()
      finalChunks.addAll(
        parallelMapOrdered(split.floorChunks) { chunk ->
          val (optChunkBuf, chunkBindings) = optimizeGeometryAndTextures(
            input = chunk.buffer,
            texMaxDim = 1024,
            reportSubProgress = false,
            runConsolidator = true,
          )
          val chunkFile = File(streamDir, chunk.glbFileName)
          writeBufferAtomically(chunkFile, optChunkBuf)
          FloorChunkMetadata(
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
          )
        },
      )
    }

    onProgress("Keshga saqlanmoqda…", 0.95f)
    val modified = current !== sourceBytes ||
      shellBindings.isNotEmpty() ||
      finalChunks.isNotEmpty() ||
      finalHlodSectors.isNotEmpty()
    if (modified && sourceBytes.remaining() >= 64 * 1024) {
      runCatching {
        writeCacheAtomically(
          glbTarget = cachedGlb,
          anchorsTarget = cachedAnchors,
          texMapTarget = cachedTexMap,
          streamTarget = cachedStreamMeta,
          hlodTarget = cachedHlodMeta,
          data = current,
          anchors = floorAnchors,
          bindings = shellBindings,
          chunks = finalChunks,
          hlodSectors = finalHlodSectors,
          levels = sourceLevels,
          levelsTarget = cachedLevelsMeta,
          lights = sourceLights,
          lightsTarget = cachedLightsMeta,
        )
        pruneCacheIfNeeded(cacheDir, keepFile = cachedGlb)
      }.onFailure { error ->
        Log.w("LumenSample", "AutoOptimizer cache write failed", error)
      }
    }

    val ms = (System.nanoTime() - startNs) / 1_000_000L
    Log.i(
      "LumenSample",
      "AutoOptimizer finished in ${ms}ms (src=${sourceBytes.remaining() / 1024}KB -> shell=${current.remaining() / 1024}KB, streamChunks=${finalChunks.size}, hlodSectors=${finalHlodSectors.size}, compressedSlots=${shellBindings.size}, lights=${sourceLights.size})",
    )
    return OptimizedModel(
      buffer = ensureDirect(current),
      floorAnchors = floorAnchors,
      shellTexBindings = shellBindings,
      streamingChunks = finalChunks,
      hlodSectors = finalHlodSectors,
      levels = sourceLevels,
      lights = sourceLights,
      fromCache = false,
      preOptimized = true,
    )
  }

  private fun <T, R> parallelMapOrdered(items: List<T>, transform: (T) -> R): List<R> {
    if (items.size <= 1) return items.map(transform)
    val workerCount = minOf(items.size, (Runtime.getRuntime().availableProcessors() - 1).coerceIn(2, 4))
    val pool = Executors.newFixedThreadPool(workerCount)
    return try {
      val futures = items.map { item -> pool.submit(Callable<R> { transform(item) }) }
      futures.map { it.get() }
    } finally {
      pool.shutdownNow()
    }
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

  internal fun writeBufferAtomically(target: File, data: ByteBuffer) {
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
    hlodTarget: File,
    data: ByteBuffer,
    anchors: Map<String, FloatArray>,
    bindings: List<BoundSlot>,
    chunks: List<FloorChunkMetadata>,
    hlodSectors: List<HlodSectorMetadata>,
    levels: List<GroundLevelDetector.LevelDatum> = emptyList(),
    levelsTarget: File? = null,
    lights: List<InteriorLightSpec> = emptyList(),
    lightsTarget: File? = null,
  ) {
    writeBufferAtomically(glbTarget, data)
    writeMetadataOnlyAtomically(anchorsTarget, texMapTarget, streamTarget, hlodTarget, anchors, bindings, chunks, hlodSectors, levelsTarget, levels, lightsTarget, lights)
  }

  internal fun writeMetadataOnlyAtomically(
    anchorsTarget: File,
    texMapTarget: File,
    streamTarget: File,
    hlodTarget: File,
    anchors: Map<String, FloatArray>,
    bindings: List<BoundSlot>,
    chunks: List<FloorChunkMetadata>,
    hlodSectors: List<HlodSectorMetadata>,
    levelsTarget: File? = null,
    levels: List<GroundLevelDetector.LevelDatum> = emptyList(),
    lightsTarget: File? = null,
    lights: List<InteriorLightSpec> = emptyList(),
  ) {
    if (lightsTarget != null && lights.isNotEmpty()) {
      val tmp = File(lightsTarget.parentFile, "${lightsTarget.name}.tmp")
      tmp.writeText(InteriorLightExtractor.serialize(lights).toString())
      if (lightsTarget.exists()) lightsTarget.delete()
      tmp.renameTo(lightsTarget)
    }
    if (levelsTarget != null && levels.isNotEmpty()) {
      val tmp = File(levelsTarget.parentFile, "${levelsTarget.name}.tmp")
      tmp.writeText(GroundLevelDetector.serializeLevels(levels).toString())
      if (levelsTarget.exists()) levelsTarget.delete()
      tmp.renameTo(levelsTarget)
    }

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

    if (hlodSectors.isNotEmpty()) {
      val arr = JSONArray()
      for (s in hlodSectors) {
        arr.put(
          JSONObject()
            .put("s", s.sectorId)
            .put("cx", s.centerX.toDouble())
            .put("cy", s.centerY.toDouble())
            .put("cz", s.centerZ.toDouble())
            .put("hx", s.halfX.toDouble())
            .put("hy", s.halfY.toDouble())
            .put("hz", s.halfZ.toDouble())
            .put("sw", s.switchInDist.toDouble())
            .put("file", s.glbFile.name)
            .put("tex", GlbCompressedTexturePipeline.serializeBindings(s.texBindings)),
        )
      }
      val tmp = File(hlodTarget.parentFile, "${hlodTarget.name}.tmp")
      tmp.writeText(arr.toString())
      if (hlodTarget.exists()) hlodTarget.delete()
      tmp.renameTo(hlodTarget)
    }
  }

  private fun readLevels(file: File): List<GroundLevelDetector.LevelDatum> {
    if (!file.isFile) return emptyList()
    return runCatching {
      GroundLevelDetector.parseLevelJsonArray(JSONArray(file.readText()))
    }.getOrDefault(emptyList())
  }

  private fun readLights(file: File): List<InteriorLightSpec> {
    if (!file.isFile) return emptyList()
    return runCatching {
      InteriorLightExtractor.parseLumenLightsJson(JSONArray(file.readText()))
    }.getOrDefault(emptyList())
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

  private fun readTexBindings(file: File): List<BoundSlot> {
    if (!file.isFile) return emptyList()
    return runCatching {
      GlbCompressedTexturePipeline.deserializeBindings(JSONArray(file.readText()))
    }.getOrDefault(emptyList())
  }

  private fun readStreamChunks(
    file: File,
    streamDir: File,
  ): List<FloorChunkMetadata> {
    if (!file.isFile || !streamDir.isDirectory) return emptyList()
    return runCatching {
      val arr = JSONArray(file.readText())
      val out = ArrayList<FloorChunkMetadata>(arr.length())
      for (i in 0 until arr.length()) {
        val o = arr.optJSONObject(i) ?: continue
        val fName = o.optString("file")
        val fFile = File(streamDir, fName)
        if (!fFile.isFile) continue
        out.add(
          FloorChunkMetadata(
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

  private fun readHlodSectors(
    file: File,
    streamDir: File,
  ): List<HlodSectorMetadata> {
    if (!file.isFile || !streamDir.isDirectory) return emptyList()
    return runCatching {
      val arr = JSONArray(file.readText())
      val out = ArrayList<HlodSectorMetadata>(arr.length())
      for (i in 0 until arr.length()) {
        val o = arr.optJSONObject(i) ?: continue
        val fName = o.optString("file")
        val fFile = File(streamDir, fName)
        if (!fFile.isFile) continue
        out.add(
          HlodSectorMetadata(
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
