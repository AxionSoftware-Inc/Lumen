package com.example.viewer_flutter.renderer.geometry

import android.content.Context
import android.util.Log
import com.example.viewer_flutter.renderer.materials.VisualizationTransmissionSanitizer
import org.json.JSONObject
import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.channels.FileChannel
import java.security.MessageDigest

/**
 * Smart multi-stage GLB auto-optimizer that runs once per imported or large model
 * off the UI thread and atomically caches the optimized `.opt.glb` on disk:
 *   1. Cache hit check (<5ms mmap load on repeat opens)
 *   2. Architectural floor slicing for tall exterior buildings
 *   3. Static primitive batching + solid backface culling (`VisualizationGlbBatcher`)
 *   4. Repeated mesh deduplication / GPU instancing (`GlbMeshInstancer`)
 *   5. Transmission sanity + oversized texture downscaling (`GlbTextureOptimizer`)
 */
internal object VisualizationAutoOptimizer {
  data class OptimizedModel(
    val buffer: ByteBuffer,
    val floorAnchors: Map<String, FloatArray>,
    val fromCache: Boolean,
    val preOptimized: Boolean,
  )

  private const val CACHE_VERSION = "opt_v1"
  private const val MAX_CACHE_BYTES = 256L * 1024L * 1024L

  fun optimize(
    context: Context,
    cacheIdentity: String,
    sourceBytes: ByteBuffer,
    isExterior: Boolean,
    isCity: Boolean,
    onProgress: (stage: String, fraction: Float) -> Unit,
  ): OptimizedModel {
    val startNs = System.nanoTime()
    val cacheDir = File(context.cacheDir, "lumen_opt_cache").apply { mkdirs() }
    val key = sha1("$CACHE_VERSION|$isExterior|$isCity|$cacheIdentity")
    val cachedGlb = File(cacheDir, "$key.opt.glb")
    val cachedAnchors = File(cacheDir, "$key.anchors.json")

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
        onProgress("Sahna tayyorlanmoqda…", 0.90f)
        Log.i("LumenSample", "AutoOptimizer cache hit ($key): ${cachedGlb.length() / 1024}KB")
        return OptimizedModel(
          buffer = mapped,
          floorAnchors = anchors,
          fromCache = true,
          preOptimized = true,
        )
      }
    }

    onProgress("Model tahlil qilinmoqda…", 0.15f)
    val floorAnchors = mutableMapOf<String, FloatArray>()
    var current = if (isExterior && !isCity) {
      onProgress("Qavatlar tahlil qilinmoqda…", 0.25f)
      runCatching {
        VisualizationFloorSlicer.sliceIntoFloorsIfNeeded(
          sourceBytes,
          targetFloors = 8,
          outFloorAnchors = floorAnchors,
        )
      }.getOrElse { error ->
        Log.w("LumenSample", "AutoOptimizer floor slicing skipped", error)
        sourceBytes
      }
    } else {
      sourceBytes
    }

    onProgress("Draw-call va statik geometriya optimizatsiyasi…", 0.48f)
    val batched = runCatching {
      VisualizationGlbBatcher.mergeByMaterialIfBeneficial(current)
    }.getOrElse { error ->
      Log.w("LumenSample", "AutoOptimizer batching skipped", error)
      current
    }
    val wasBatched = batched !== current
    current = batched

    onProgress("Takroriy obyektlar instancing qilinmoqda…", 0.68f)
    val instanced = runCatching {
      GlbMeshInstancer.instancingIfBeneficial(current)
    }.getOrElse { error ->
      Log.w("LumenSample", "AutoOptimizer instancing skipped", error)
      GlbMeshInstancer.Result(current, 0, 0, 0, false)
    }
    if (instanced.modified) {
      Log.i(
        "LumenSample",
        "Instanced GLB: ${instanced.originalMeshes} -> ${instanced.uniqueMeshes} unique meshes across ${instanced.totalMeshNodes} nodes",
      )
      current = instanced.buffer
    }

    if (!wasBatched) {
      current = runCatching {
        VisualizationTransmissionSanitizer.sanitize(current)
      }.getOrElse { error ->
        Log.w("LumenSample", "AutoOptimizer transmission sanitize skipped", error)
        current
      }
    }

    onProgress("Teksturalar mobil GPU ga moslashtirilmoqda…", 0.84f)
    current = runCatching {
      GlbTextureOptimizer.optimizeStandaloneGlb(current)
    }.getOrElse { error ->
      Log.w("LumenSample", "AutoOptimizer texture optimization skipped", error)
      current
    }

    onProgress("Keshga saqlanmoqda…", 0.95f)
    val modified = current !== sourceBytes
    if (modified && sourceBytes.remaining() >= 512 * 1024) {
      runCatching {
        writeCacheAtomically(cachedGlb, cachedAnchors, current, floorAnchors)
        pruneCacheIfNeeded(cacheDir, keepFile = cachedGlb)
      }.onFailure { error ->
        Log.w("LumenSample", "AutoOptimizer cache write failed", error)
      }
    }

    val ms = (System.nanoTime() - startNs) / 1_000_000L
    Log.i(
      "LumenSample",
      "AutoOptimizer finished in ${ms}ms (src=${sourceBytes.remaining() / 1024}KB -> opt=${current.remaining() / 1024}KB)",
    )
    return OptimizedModel(
      buffer = ensureDirect(current),
      floorAnchors = floorAnchors,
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

  private fun writeCacheAtomically(
    glbTarget: File,
    anchorsTarget: File,
    data: ByteBuffer,
    anchors: Map<String, FloatArray>,
  ) {
    val tmpGlb = File(glbTarget.parentFile, "${glbTarget.name}.tmp")
    val dup = data.duplicate()
    tmpGlb.outputStream().use { out ->
      val chunk = ByteArray(64 * 1024)
      while (dup.hasRemaining()) {
        val n = minOf(chunk.size, dup.remaining())
        dup.get(chunk, 0, n)
        out.write(chunk, 0, n)
      }
    }
    if (glbTarget.exists()) glbTarget.delete()
    tmpGlb.renameTo(glbTarget)

    if (anchors.isNotEmpty()) {
      val root = JSONObject()
      for ((k, v) in anchors) {
        root.put(k, org.json.JSONArray().apply { for (f in v) put(f.toDouble()) })
      }
      val tmpAnchors = File(anchorsTarget.parentFile, "${anchorsTarget.name}.tmp")
      tmpAnchors.writeText(root.toString())
      if (anchorsTarget.exists()) anchorsTarget.delete()
      tmpAnchors.renameTo(anchorsTarget)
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

  private fun pruneCacheIfNeeded(cacheDir: File, keepFile: File) {
    val files = cacheDir.listFiles()?.toList() ?: return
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
