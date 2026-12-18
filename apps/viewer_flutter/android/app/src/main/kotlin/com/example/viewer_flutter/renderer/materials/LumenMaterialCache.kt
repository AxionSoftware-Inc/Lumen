package com.example.viewer_flutter.renderer.materials

import android.content.Context
import android.util.Log
import com.google.android.filament.Engine
import com.google.android.filament.Material
import com.google.android.filament.filamat.MaterialBuilder
import com.google.android.filament.filamat.MaterialPackage
import java.io.File
import java.nio.ByteBuffer
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger

/**
 * In-memory and atomic on-disk `.filamat` shader package cache shared across scene
 * loads. Eliminates 2-8s main-thread `MaterialBuilder` / `glslang` compilation stalls
 * when opening or switching models, and safely serializes background prewarming.
 */
internal object LumenMaterialCache {
  private const val TAG = "LumenSample"
  private const val CACHE_VERSION = "mat_v1_fl1716"

  @Volatile
  private var matCacheDir: File? = null

  @Volatile
  private var texCacheDir: File? = null

  private val memCache = ConcurrentHashMap<String, ByteArray>()
  private val urgentWaiters = AtomicInteger(0)
  private val compileLock = Any()

  fun hasUrgentWaiter(): Boolean = urgentWaiters.get() > 0
  private val ioExecutor = Executors.newSingleThreadExecutor { runnable ->
    Thread(runnable, "lumen-mat-cache-io").apply { isDaemon = true }
  }

  fun init(context: Context) {
    if (matCacheDir == null) {
      matCacheDir = File(context.cacheDir, "lumen_mat_cache").apply { mkdirs() }
    }
    if (texCacheDir == null) {
      texCacheDir = File(context.cacheDir, "lumen_opt_cache/tex").apply { mkdirs() }
    }
  }

  fun bundledTexCacheDir(): File? = texCacheDir

  fun makeCacheKey(name: String, featureLevelOrdinal: Int, signature: String): String {
    val safeName = name.replace(Regex("[^A-Za-z0-9_]+"), "_").trim('_').ifEmpty { "Shader" }
    return "${safeName}_fl${featureLevelOrdinal}_${CACHE_VERSION}_${sha1Hex(signature).take(16)}"
  }

  fun getOrCompileBytes(
    name: String,
    featureLevel: Engine.FeatureLevel,
    signature: String,
    buildPackage: (Engine.FeatureLevel) -> MaterialPackage,
  ): ByteArray? {
    val key = makeCacheKey(name, featureLevel.ordinal, signature)
    memCache[key]?.let { return it }

    val dir = matCacheDir
    if (dir != null) {
      val diskFile = File(dir, "$key.filamat")
      if (diskFile.isFile && diskFile.length() >= 32L) {
        val t0 = System.nanoTime()
        val diskBytes = runCatching { diskFile.readBytes() }.getOrNull()
        if (diskBytes != null && diskBytes.size >= 32) {
          memCache[key] = diskBytes
          val ms = (System.nanoTime() - t0) / 1_000_000L
          Log.i(TAG, "LumenMatCache: $name hit(disk) in ${ms}ms (${diskBytes.size / 1024}KB)")
          return diskBytes
        }
      }
    }

    return compileFresh(key, name, featureLevel, buildPackage)
  }

  fun getOrCompile(
    engine: Engine,
    name: String,
    signature: String,
    buildPackage: (Engine.FeatureLevel) -> MaterialPackage,
  ): Material? {
    val fl = engine.activeFeatureLevel
    val bytes = run {
      urgentWaiters.incrementAndGet()
      try {
        getOrCompileBytes(name, fl, signature, buildPackage)
      } finally {
        urgentWaiters.decrementAndGet()
      }
    } ?: return null
    val built = buildFromBytes(engine, bytes)
    if (built != null) return built

    // Cache entry may be corrupt or from an incompatible build; invalidate and recompile once.
    val key = makeCacheKey(name, fl.ordinal, signature)
    memCache.remove(key)
    matCacheDir?.let { File(it, "$key.filamat").delete() }
    urgentWaiters.incrementAndGet()
    val fresh = try {
      compileFresh(key, name, fl, buildPackage)
    } finally {
      urgentWaiters.decrementAndGet()
    } ?: return null
    return buildFromBytes(engine, fresh)
  }

  fun prewarmBytes(
    name: String,
    featureLevel: Engine.FeatureLevel,
    signature: String,
    buildPackage: (Engine.FeatureLevel) -> MaterialPackage,
  ) {
    if (hasUrgentWaiter()) return
    runCatching {
      getOrCompileBytes(name, featureLevel, signature, buildPackage)
    }.onFailure { err ->
      Log.w(TAG, "LumenMatCache: prewarm failed for $name", err)
    }
  }

  private fun compileFresh(
    key: String,
    name: String,
    featureLevel: Engine.FeatureLevel,
    buildPackage: (Engine.FeatureLevel) -> MaterialPackage,
  ): ByteArray? = synchronized(compileLock) {
    memCache[key]?.let { return it }
    val t0 = System.nanoTime()
    MaterialBuilder.init()
    val pkg = buildPackage(featureLevel)
    if (!pkg.isValid) {
      Log.w(TAG, "LumenMatCache: MaterialPackage invalid for $name")
      return null
    }
    val buf = pkg.buffer.duplicate()
    buf.rewind()
    val bytes = ByteArray(buf.remaining())
    buf.get(bytes)
    if (bytes.size < 32) return null

    memCache[key] = bytes
    val ms = (System.nanoTime() - t0) / 1_000_000L
    Log.i(TAG, "LumenMatCache: $name compiled in ${ms}ms (${bytes.size / 1024}KB)")

    val dir = matCacheDir
    if (dir != null) {
      ioExecutor.execute {
        runCatching {
          dir.mkdirs()
          val dst = File(dir, "$key.filamat")
          val tmp = File(dir, "$key.filamat.tmp")
          tmp.writeBytes(bytes)
          if (dst.exists()) dst.delete()
          if (!tmp.renameTo(dst)) tmp.delete()
        }.onFailure { err ->
          Log.w(TAG, "LumenMatCache: disk write failed for $name", err)
        }
      }
    }
    bytes
  }

  private fun buildFromBytes(engine: Engine, bytes: ByteArray): Material? = runCatching {
    val direct = ByteBuffer.allocateDirect(bytes.size)
    direct.put(bytes)
    direct.flip()
    Material.Builder().payload(direct, direct.remaining()).build(engine)
  }.onFailure { err ->
    Log.w(TAG, "LumenMatCache: Material.Builder payload failed", err)
  }.getOrNull()

  private fun sha1Hex(text: String): String {
    val digest = MessageDigest.getInstance("SHA-1").digest(text.toByteArray(Charsets.UTF_8))
    return digest.joinToString("") { "%02x".format(it) }
  }
}
