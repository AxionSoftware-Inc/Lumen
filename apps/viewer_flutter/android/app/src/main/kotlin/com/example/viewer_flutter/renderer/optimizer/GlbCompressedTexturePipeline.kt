package com.example.viewer_flutter.renderer.optimizer

import com.example.viewer_flutter.renderer.geometry.GlbBinaryPacker
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.util.Log
import com.example.viewer_flutter.renderer.materials.LumenTexCompressor
import com.example.viewer_flutter.renderer.materials.VisualizationGlbMaterials
import com.google.android.filament.Engine
import com.google.android.filament.MaterialInstance
import com.google.android.filament.Texture
import com.google.android.filament.TextureSampler
import com.google.android.filament.gltfio.FilamentAsset
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * Compresses large glTF PNG/JPEG textures (`baseColor`, `metallicRoughness`,
 * `occlusion`, `emissive`) into cached hardware-compressed ETC2 `.ltex` mipmaps
 * (4x-8x lower VRAM), swaps GLB placeholders to tiny 16x16 micro-thumbnails so
 * `ResourceLoader` allocates ~0 MB uncompressed RGBA8 VRAM, and leaves native
 * `image/ktx2` (`KHR_texture_basisu`) images untouched for `Ktx2Provider`.
 */
internal object GlbCompressedTexturePipeline {
  data class BoundSlot(
    val materialIndex: Int,
    val materialName: String,
    val slotParam: String,
    val ltexFileName: String,
    val wrapS: TextureSampler.WrapMode,
    val wrapT: TextureSampler.WrapMode,
    val maxMipLevels: Int = Int.MAX_VALUE,
  )

  data class TexturePrepareResult(
    val buffer: ByteBuffer,
    val bindings: List<BoundSlot>,
    val encodedCount: Int,
    val estimatedSavedVramBytes: Long,
  )

  private const val MIN_PIXELS_TO_COMPRESS = 128
  private val texEncodeLocks = ConcurrentHashMap<String, Any>()

  /**
   * Ref-counted GPU ETC2 texture pool shared across shell, HLOD sectors, and
   * streamed floor chunks of a single [FilamentAsset] lifecycle to avoid duplicate VRAM.
   */
  internal class SharedTexturePool(private val engine: Engine) {
    private data class Entry(
      val texture: Texture,
      val vramBytes: Long,
      var refCount: Int,
    )

    private val entries = HashMap<Pair<String, Int>, Entry>()
    var totalVramBytes: Long = 0L
      private set
    val totalTextures: Int get() = entries.size

    fun acquire(file: File, maxMipLevels: Int): Pair<Texture, Long>? {
      val key = file.name to maxMipLevels
      entries[key]?.let { existing ->
        existing.refCount++
        return existing.texture to 0L
      }
      val (tex, vramRaw) = LumenTexCompressor.loadTextureFromLtex(engine, file, maxMipLevels) ?: return null
      val vram = vramRaw.toLong()
      entries[key] = Entry(tex, vram, refCount = 1)
      totalVramBytes += vram
      return tex to vram
    }

    fun release(keys: Collection<Pair<String, Int>>) {
      for (key in keys) {
        val entry = entries[key] ?: continue
        entry.refCount--
        if (entry.refCount <= 0) {
          entries.remove(key)
          totalVramBytes = (totalVramBytes - entry.vramBytes).coerceAtLeast(0L)
          engine.destroyTexture(entry.texture)
        }
      }
    }

    fun destroyAll() {
      for (entry in entries.values) {
        engine.destroyTexture(entry.texture)
      }
      entries.clear()
      totalVramBytes = 0L
    }
  }

  data class BoundTextures(
    val ownedTextures: List<Texture>,
    val poolKeys: List<Pair<String, Int>>,
    private val pool: SharedTexturePool? = null,
  ) {
    fun destroy(engine: Engine) {
      if (pool != null && poolKeys.isNotEmpty()) {
        pool.release(poolKeys)
      }
      ownedTextures.forEach(engine::destroyTexture)
    }
  }

  fun prepareCompressedTextures(
    context: Context,
    source: ByteBuffer,
    maxDimension: Int = 1024,
  ): TexturePrepareResult {
    if (!LumenTexCompressor.isAvailable) {
      return TexturePrepareResult(source, emptyList(), 0, 0L)
    }
    val buf = source.duplicate().order(ByteOrder.LITTLE_ENDIAN)
    if (buf.remaining() < 28 || buf.getInt(0) != GlbBinaryPacker.GLB_MAGIC || buf.getInt(4) != 2) {
      return TexturePrepareResult(source, emptyList(), 0, 0L)
    }
    var jsonBytes: ByteArray? = null
    var binStart = -1
    var binLen = 0
    var pos = 12
    val limit = buf.limit()
    while (pos + 8 <= limit) {
      val chunkLen = buf.getInt(pos)
      val chunkType = buf.getInt(pos + 4)
      val dataStart = pos + 8
      if (chunkLen < 0 || dataStart + chunkLen > limit) break
      if (chunkType == GlbBinaryPacker.CHUNK_JSON) {
        jsonBytes = ByteArray(chunkLen)
        buf.position(dataStart)
        buf.get(jsonBytes)
      } else if (chunkType == GlbBinaryPacker.CHUNK_BIN) {
        binStart = dataStart
        binLen = chunkLen
      }
      pos = dataStart + ((chunkLen + 3) and 3.inv())
    }
    if (jsonBytes == null || binStart < 0 || binLen <= 0) {
      return TexturePrepareResult(source, emptyList(), 0, 0L)
    }

    val root = runCatching {
      JSONObject(String(jsonBytes, Charsets.UTF_8).trimEnd('\u0000', ' '))
    }.getOrNull() ?: return TexturePrepareResult(source, emptyList(), 0, 0L)

    val images = root.optJSONArray("images") ?: return TexturePrepareResult(source, emptyList(), 0, 0L)
    val textures = root.optJSONArray("textures") ?: return TexturePrepareResult(source, emptyList(), 0, 0L)
    val materials = root.optJSONArray("materials") ?: return TexturePrepareResult(source, emptyList(), 0, 0L)
    val samplers = root.optJSONArray("samplers")
    val bufferViews = root.optJSONArray("bufferViews") ?: return TexturePrepareResult(source, emptyList(), 0, 0L)

    // Collect texture usage roles per image index so we choose sRGB vs linear accurately
    // and leave normalTexture untouched as crisp PNG (no ETC1/2 tangent distortion).
    data class SlotUse(
      val matIdx: Int,
      val matName: String,
      val slotParam: String,
      val texIdx: Int,
      val imgIdx: Int,
      val isSrgb: Boolean,
      val preserveAlpha: Boolean,
      val wrapS: TextureSampler.WrapMode,
      val wrapT: TextureSampler.WrapMode,
    )

    data class CompressVariant(val imgIdx: Int, val isSrgb: Boolean)

    val slotUses = mutableListOf<SlotUse>()
    val normalImages = mutableSetOf<Int>()
    val alphaImages = mutableSetOf<Int>()
    val compressibleVariants = linkedSetOf<CompressVariant>()

    fun resolveImgAndSampler(texIdx: Int): Triple<Int, TextureSampler.WrapMode, TextureSampler.WrapMode>? {
      val texObj = textures.optJSONObject(texIdx) ?: return null
      // Skip KHR_texture_basisu (.ktx2) — Filament Ktx2Provider handles it natively.
      val extensions = texObj.optJSONObject("extensions")
      val ktxSrc = extensions?.optJSONObject("KHR_texture_basisu")?.optInt("source", -1) ?: -1
      if (ktxSrc >= 0) return null
      val webpSrc = extensions?.optJSONObject("EXT_texture_webp")?.optInt("source", -1) ?: -1
      val imgIdx = if (webpSrc >= 0) webpSrc else texObj.optInt("source", -1)
      if (imgIdx !in 0 until images.length()) return null
      val imgObj = images.optJSONObject(imgIdx) ?: return null
      if (imgObj.optString("mimeType").equals("image/ktx2", ignoreCase = true)) return null
      val samplerIdx = texObj.optInt("sampler", -1)
      val samplerObj = if (samplerIdx in 0 until (samplers?.length() ?: 0)) samplers?.optJSONObject(samplerIdx) else null
      val wrapS = toWrapMode(samplerObj?.optInt("wrapS", 10497) ?: 10497)
      val wrapT = toWrapMode(samplerObj?.optInt("wrapT", 10497) ?: 10497)
      return Triple(imgIdx, wrapS, wrapT)
    }

    val referencedMatIndices = HashSet<Int>()
    root.optJSONArray("meshes")?.let { meshesArr ->
      for (m in 0 until meshesArr.length()) {
        val prims = meshesArr.optJSONObject(m)?.optJSONArray("primitives") ?: continue
        for (p in 0 until prims.length()) {
          val matIdx = prims.optJSONObject(p)?.optInt("material", -1) ?: -1
          if (matIdx >= 0) referencedMatIndices.add(matIdx)
        }
      }
    }

    for (mIdx in 0 until materials.length()) {
      if (referencedMatIndices.isNotEmpty() && mIdx !in referencedMatIndices) continue
      val mat = materials.optJSONObject(mIdx) ?: continue
      val matName = mat.optString("name")
      val alphaMode = mat.optString("alphaMode")
      val preserveAlpha = alphaMode == "BLEND" || alphaMode == "MASK"
      val pbr = mat.optJSONObject("pbrMetallicRoughness")
      val matExt = mat.optJSONObject("extensions")

      mat.optJSONObject("normalTexture")?.optInt("index", -1)?.takeIf { it >= 0 }?.let { tIdx ->
        resolveImgAndSampler(tIdx)?.first?.let { normalImages.add(it) }
      }
      matExt?.optJSONObject("KHR_materials_clearcoat")?.optJSONObject("clearcoatNormalTexture")
        ?.optInt("index", -1)?.takeIf { it >= 0 }?.let { tIdx ->
          resolveImgAndSampler(tIdx)?.first?.let { normalImages.add(it) }
        }
      pbr?.optJSONObject("baseColorTexture")?.optInt("index", -1)?.takeIf { it >= 0 }?.let { tIdx ->
        resolveImgAndSampler(tIdx)?.let { (imgIdx, ws, wt) ->
          if (preserveAlpha) alphaImages.add(imgIdx)
          compressibleVariants.add(CompressVariant(imgIdx, isSrgb = true))
          slotUses.add(SlotUse(mIdx, matName, "baseColorMap", tIdx, imgIdx, isSrgb = true, preserveAlpha = preserveAlpha, wrapS = ws, wrapT = wt))
        }
      }
      pbr?.optJSONObject("metallicRoughnessTexture")?.optInt("index", -1)?.takeIf { it >= 0 }?.let { tIdx ->
        resolveImgAndSampler(tIdx)?.let { (imgIdx, ws, wt) ->
          compressibleVariants.add(CompressVariant(imgIdx, isSrgb = false))
          slotUses.add(SlotUse(mIdx, matName, "metallicRoughnessMap", tIdx, imgIdx, isSrgb = false, preserveAlpha = false, wrapS = ws, wrapT = wt))
        }
      }
      mat.optJSONObject("occlusionTexture")?.optInt("index", -1)?.takeIf { it >= 0 }?.let { tIdx ->
        resolveImgAndSampler(tIdx)?.let { (imgIdx, ws, wt) ->
          compressibleVariants.add(CompressVariant(imgIdx, isSrgb = false))
          slotUses.add(SlotUse(mIdx, matName, "occlusionMap", tIdx, imgIdx, isSrgb = false, preserveAlpha = false, wrapS = ws, wrapT = wt))
        }
      }
      mat.optJSONObject("emissiveTexture")?.optInt("index", -1)?.takeIf { it >= 0 }?.let { tIdx ->
        resolveImgAndSampler(tIdx)?.let { (imgIdx, ws, wt) ->
          compressibleVariants.add(CompressVariant(imgIdx, isSrgb = true))
          slotUses.add(SlotUse(mIdx, matName, "emissiveMap", tIdx, imgIdx, isSrgb = true, preserveAlpha = false, wrapS = ws, wrapT = wt))
        }
      }
    }

    // Do not compress an image to ETC2 if the exact same image is also used as a normalMap.
    compressibleVariants.removeAll { it.imgIdx in normalImages }
    if (compressibleVariants.isEmpty()) {
      return TexturePrepareResult(source, emptyList(), 0, 0L)
    }

    val texCacheDir = File(context.cacheDir, "lumen_opt_cache/tex").apply { mkdirs() }
    val boundsOpts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    val variantToLtex = mutableMapOf<CompressVariant, String>()
    val compressedImageIndices = mutableSetOf<Int>()
    val constantImageIndices = mutableSetOf<Int>()
    val microThumbs = mutableMapOf<Int, ByteArray>()
    var savedVramBytes = 0L
    var skippedConstant = 0
    var skippedCorrupt = 0

    for (variant in compressibleVariants) {
      val imgIdx = variant.imgIdx
      if (imgIdx in constantImageIndices) continue
      val img = images.optJSONObject(imgIdx) ?: continue
      val bvIdx = img.optInt("bufferView", -1)
      if (bvIdx !in 0 until bufferViews.length()) continue
      val bv = bufferViews.getJSONObject(bvIdx)
      val off = binStart + bv.optInt("byteOffset", 0)
      val len = bv.optInt("byteLength", 0)
      if (len <= 0 || off < binStart || off + len > limit) {
        skippedCorrupt++
        continue
      }

      val rawBytes = ByteArray(len)
      buf.position(off)
      buf.get(rawBytes)
      boundsOpts.outWidth = 0
      boundsOpts.outHeight = 0
      BitmapFactory.decodeByteArray(rawBytes, 0, rawBytes.size, boundsOpts)
      if (boundsOpts.outWidth <= 0 || boundsOpts.outHeight <= 0) {
        skippedCorrupt++
        continue
      }
      val maxDim = max(boundsOpts.outWidth, boundsOpts.outHeight)
      if (maxDim < MIN_PIXELS_TO_COMPRESS) continue

      val atlasImage = GlbTextureAtlas.isAtlasImage(img)
      val dimensionLimit = if (atlasImage) GlbTextureAtlas.PAGE_SIZE else maxDimension
      val isSrgb = variant.isSrgb
      val wantAlpha = isSrgb && (imgIdx in alphaImages)
      val cacheName = "${sha1(rawBytes)}_${isSrgb}_${wantAlpha}_$dimensionLimit.ltex"
      val cacheFile = File(texCacheDir, cacheName)

      if (!cacheFile.isFile || cacheFile.length() < 28L) {
        val lock = texEncodeLocks.computeIfAbsent(cacheName) { Any() }
        synchronized(lock) {
          if (!cacheFile.isFile || cacheFile.length() < 28L) {
            var sample = 1
            while ((maxDim / (sample * 2)) >= dimensionLimit) sample *= 2
            val decOpts = BitmapFactory.Options().apply { inSampleSize = sample }
            val decoded = BitmapFactory.decodeByteArray(rawBytes, 0, rawBytes.size, decOpts)
            if (decoded != null) {
              try {
                // Do not waste a large ETC2 .ltex file on a degenerate solid-color texture;
                // GlbTextureOptimizer will collapse it to a tiny 4x4 PNG (~100 bytes).
                if (!atlasImage && GlbTextureOptimizer.detectConstantColor(decoded) != null) {
                  constantImageIndices.add(imgIdx)
                  skippedConstant++
                  return@synchronized
                }
                val encoded = LumenTexCompressor.encodeBitmapToLtex(
                  bitmap = decoded,
                  isSrgb = isSrgb,
                  preserveAlpha = wantAlpha,
                  maxDimension = dimensionLimit,
                )
                if (encoded != null) {
                  val tmp = File(texCacheDir, "$cacheName.${Thread.currentThread().id}.tmp")
                  tmp.writeBytes(encoded)
                  if (cacheFile.exists()) cacheFile.delete()
                  if (!tmp.renameTo(cacheFile)) {
                    tmp.copyTo(cacheFile, overwrite = true)
                    tmp.delete()
                  }
                }
              } finally {
                if (imgIdx !in constantImageIndices && imgIdx !in microThumbs) {
                  microThumbs[imgIdx] = buildMicroThumbPng(decoded)
                }
                decoded.recycle()
              }
            } else {
              skippedCorrupt++
            }
          }
        }
      }
      if (imgIdx in constantImageIndices) continue
      if (imgIdx !in microThumbs && cacheFile.isFile && cacheFile.length() >= 28L) {
        val decOpts = BitmapFactory.Options().apply {
          inSampleSize = max(1, maxDim / 32)
        }
        BitmapFactory.decodeByteArray(rawBytes, 0, rawBytes.size, decOpts)?.let { thumbSrc ->
          microThumbs[imgIdx] = buildMicroThumbPng(thumbSrc)
          thumbSrc.recycle()
        }
      }

      if (cacheFile.isFile && cacheFile.length() >= 28L) {
        variantToLtex[variant] = cacheName
        if (compressedImageIndices.add(imgIdx)) {
          val w = boundsOpts.outWidth.coerceAtMost(dimensionLimit)
          val h = boundsOpts.outHeight.coerceAtMost(dimensionLimit)
          val uncompressedMipVram = (w.toLong() * h.toLong() * 4L * 4L) / 3L
          savedVramBytes += (uncompressedMipVram - cacheFile.length()).coerceAtLeast(0L)
        }
      }
    }

    if (variantToLtex.isEmpty()) {
      return TexturePrepareResult(source, emptyList(), 0, 0L)
    }

    // Repack GLB swapping compressed image bufferViews for tiny 16x16 micro-thumbnails.
    val packer = GlbBinaryPacker()
    val accessors = root.optJSONArray("accessors") ?: JSONArray()
    for (a in 0 until accessors.length()) {
      val bvIdx = accessors.optJSONObject(a)?.optInt("bufferView", -1) ?: -1
      val target = if (bvIdx in 0 until bufferViews.length()) {
        bufferViews.getJSONObject(bvIdx).optInt("target").takeIf { it == 34962 || it == 34963 }
      } else null
      packer.copyAccessor(buf, accessors, bufferViews, binStart, a, target)
        ?: return TexturePrepareResult(source, emptyList(), 0, 0L)
    }

    val copiedBv = mutableMapOf<Int, Int>()
    for (i in 0 until images.length()) {
      val img = images.optJSONObject(i) ?: continue
      val micro = microThumbs[i]?.takeIf { i in compressedImageIndices }
      if (micro != null) {
        img.put("bufferView", packer.appendAlignedBin(micro))
        img.put("mimeType", "image/png")
      } else {
        val origBvIdx = img.optInt("bufferView", -1)
        if (origBvIdx in 0 until bufferViews.length()) {
          val newBv = copiedBv.getOrPut(origBvIdx) {
            val bv = bufferViews.getJSONObject(origBvIdx)
            val raw = ByteArray(bv.optInt("byteLength", 0))
            buf.position(binStart + bv.optInt("byteOffset", 0))
            buf.get(raw)
            packer.appendAlignedBin(raw)
          }
          img.put("bufferView", newBv)
        }
      }
    }

    // When a WebP image is replaced with a PNG micro-thumbnail, promote its source
    // out of EXT_texture_webp so strict glTF parsers never see a PNG tagged as WebP.
    var anyWebpRemaining = false
    for (t in 0 until textures.length()) {
      val tex = textures.optJSONObject(t) ?: continue
      val exts = tex.optJSONObject("extensions") ?: continue
      val webpExt = exts.optJSONObject("EXT_texture_webp") ?: continue
      val srcIdx = webpExt.optInt("source", -1)
      if (srcIdx in compressedImageIndices && microThumbs[srcIdx] != null) {
        if (!tex.has("source")) tex.put("source", srcIdx)
        exts.remove("EXT_texture_webp")
        if (exts.length() == 0) tex.remove("extensions")
      } else {
        anyWebpRemaining = true
      }
    }
    if (!anyWebpRemaining) {
      for (key in listOf("extensionsUsed", "extensionsRequired")) {
        val arr = root.optJSONArray(key) ?: continue
        val filtered = JSONArray()
        for (i in 0 until arr.length()) {
          val v = arr.optString(i)
          if (v != "EXT_texture_webp") filtered.put(v)
        }
        if (filtered.length() == 0) root.remove(key) else root.put(key, filtered)
      }
    }

    val meshes = root.optJSONArray("meshes") ?: JSONArray()
    val nodes = root.optJSONArray("nodes") ?: JSONArray()
    val activeScene = root.optInt("scene", 0).coerceAtLeast(0)
    val sceneNodes = root.optJSONArray("scenes")?.optJSONObject(activeScene)?.optJSONArray("nodes")
      ?: JSONArray().apply { for (i in 0 until nodes.length()) put(i) }
    val packed = packer.finalizeGlb(root, meshes, nodes, sceneNodes)

    val bindings = slotUses.mapNotNull { use ->
      val ltexName = variantToLtex[CompressVariant(use.imgIdx, use.isSrgb)] ?: return@mapNotNull null
      BoundSlot(
        materialIndex = use.matIdx,
        materialName = use.matName,
        slotParam = use.slotParam,
        ltexFileName = ltexName,
        wrapS = use.wrapS,
        wrapT = use.wrapT,
        maxMipLevels = if (images.optJSONObject(use.imgIdx)?.let(GlbTextureAtlas::isAtlasImage) == true)
          GlbTextureAtlas.MIP_LEVELS else Int.MAX_VALUE,
      )
    }

    Log.i(
      "LumenSample",
      "GPU TexComp: ${variantToLtex.size} texture variant(s) -> ETC2 hardware mipmaps (saved ~${savedVramBytes / (1024 * 1024)} MB VRAM, skippedConst=$skippedConstant, skippedCorrupt=$skippedCorrupt)",
    )
    return TexturePrepareResult(
      buffer = packed,
      bindings = bindings,
      encodedCount = variantToLtex.size,
      estimatedSavedVramBytes = savedVramBytes,
    )
  }

  /**
   * Binds cached hardware-compressed `.ltex` textures onto [asset]'s Ubershader
   * [MaterialInstance]s and returns [BoundTextures] for lifecycle cleanup.
   */
  fun bindCompressedTexturesPooled(
    context: Context,
    engine: Engine,
    asset: FilamentAsset,
    layout: VisualizationGlbMaterials?,
    bindings: List<BoundSlot>,
    sharedPool: SharedTexturePool? = null,
  ): BoundTextures {
    if (bindings.isEmpty() || !LumenTexCompressor.supportsEtc2(engine)) {
      return BoundTextures(emptyList(), emptyList(), sharedPool)
    }
    val texCacheDir = File(context.cacheDir, "lumen_opt_cache/tex")
    val byMatIndex = bindings.groupBy { it.materialIndex }
    val loadedTextures = mutableMapOf<Pair<String, Int>, Texture>()
    val acquiredPoolKeys = mutableListOf<Pair<String, Int>>()
    val ownedList = mutableListOf<Texture>()
    var totalUploadedVram = 0L

    fun getOrLoadTex(slot: BoundSlot): Texture? {
      val key = slot.ltexFileName to slot.maxMipLevels
      loadedTextures[key]?.let { return it }
      val file = File(texCacheDir, slot.ltexFileName)
      val loaded = if (sharedPool != null) {
        val res = sharedPool.acquire(file, slot.maxMipLevels) ?: return null
        acquiredPoolKeys.add(key)
        res
      } else {
        val res = LumenTexCompressor.loadTextureFromLtex(engine, file, slot.maxMipLevels) ?: return null
        ownedList.add(res.first)
        res.first to res.second.toLong()
      }
      loadedTextures[key] = loaded.first
      totalUploadedVram += loaded.second
      return loaded.first
    }

    val rm = engine.renderableManager
    val boundMatHandles = mutableSetOf<Long>()
    val instanceByMatIndex = mutableMapOf<Int, MutableSet<MaterialInstance>>()

    // Pass 1: exact per-renderable slot lookup via layout.
    if (layout != null) {
      for (entity in asset.renderableEntities) {
        val rInst = rm.getInstance(entity)
        if (rInst == 0) continue
        val count = rm.getPrimitiveCount(rInst)
        val names = List(count) { rm.getMaterialInstanceAt(rInst, it).name.orEmpty() }
        val slots = layout.primitives(asset.getName(entity).orEmpty(), names) ?: continue
        for (p in 0 until count) {
          val matIdx = slots.getOrNull(p)?.material ?: continue
          val mi = rm.getMaterialInstanceAt(rInst, p)
          instanceByMatIndex.getOrPut(matIdx) { mutableSetOf() }.add(mi)
        }
      }
    }

    // Pass 2: match missed material indices by exact and quote-normalized material name
    // across ALL renderable entities (handles duplicate node names, split sub-meshes, and
    // Filament/cgltf returning un-unescaped JSON quotes like `2\" x 8\"` for Revit inch names).
    fun normalizeMatName(s: String): String =
      s.replace("\\u0022", "")
        .replace("\\u0027", "")
        .replace("\\\"", "")
        .replace("\\", "")
        .replace("\"", "")
        .replace("'", "")
        .trim()
        .lowercase(java.util.Locale.ROOT)

    val directInstances = runCatching { asset.instance.materialInstances }.getOrNull()
    val instancesByName = HashMap<String, MutableSet<MaterialInstance>>()
    val instancesByNormName = HashMap<String, MutableSet<MaterialInstance>>()
    fun indexInstance(mi: MaterialInstance) {
      val n = mi.name.orEmpty()
      if (n.isEmpty()) return
      instancesByName.getOrPut(n) { mutableSetOf() }.add(mi)
      val norm = normalizeMatName(n)
      if (norm.isNotEmpty()) instancesByNormName.getOrPut(norm) { mutableSetOf() }.add(mi)
    }
    for (entity in asset.renderableEntities) {
      val rInst = rm.getInstance(entity)
      if (rInst == 0) continue
      val count = rm.getPrimitiveCount(rInst)
      for (p in 0 until count) {
        indexInstance(rm.getMaterialInstanceAt(rInst, p))
      }
    }
    if (directInstances != null) {
      for (mi in directInstances) indexInstance(mi)
    }
    for ((matIdx, slotList) in byMatIndex) {
      if (matIdx in instanceByMatIndex) continue
      val expectedNames = slotList.map { it.materialName }.filter { it.isNotEmpty() }.toSet()
      for (name in expectedNames) {
        instancesByName[name]?.let { matched ->
          instanceByMatIndex.getOrPut(matIdx) { mutableSetOf() }.addAll(matched)
        }
      }
      if (matIdx in instanceByMatIndex) continue
      for (name in expectedNames) {
        val norm = normalizeMatName(name)
        instancesByNormName[norm]?.let { matched ->
          instanceByMatIndex.getOrPut(matIdx) { mutableSetOf() }.addAll(matched)
        }
      }
      if (matIdx in instanceByMatIndex) continue
      if (directInstances != null && matIdx in directInstances.indices) {
        val candidate = directInstances[matIdx]
        val instName = candidate.name.orEmpty()
        val instNorm = normalizeMatName(instName)
        if (expectedNames.isEmpty() || instName in expectedNames || expectedNames.any { normalizeMatName(it) == instNorm }) {
          instanceByMatIndex.getOrPut(matIdx) { mutableSetOf() }.add(candidate)
        }
      }
    }

    var boundSlotCount = 0
    val unboundDetails = mutableListOf<String>()
    for ((matIdx, slotList) in byMatIndex) {
      val targets = instanceByMatIndex[matIdx]
      if (targets.isNullOrEmpty()) {
        for (slot in slotList) unboundDetails.add("${slot.materialName}#${slot.slotParam}(noMI)")
        continue
      }
      val slotBoundAny = BooleanArray(slotList.size)
      for (mi in targets) {
        if (!boundMatHandles.add(mi.nativeObject * 31L + matIdx)) continue
        val mat = mi.material
        for (si in slotList.indices) {
          val slot = slotList[si]
          if (!mat.hasParameter(slot.slotParam)) continue
          val tex = getOrLoadTex(slot) ?: continue
          val sampler = TextureSampler(
            TextureSampler.MinFilter.LINEAR_MIPMAP_LINEAR,
            TextureSampler.MagFilter.LINEAR,
            slot.wrapS,
          ).apply {
            wrapModeT = slot.wrapT
            anisotropy = if (slot.maxMipLevels == Int.MAX_VALUE) 8.0f else 1.0f
          }
          mi.setParameter(slot.slotParam, tex, sampler)
          slotBoundAny[si] = true
          boundSlotCount++
        }
      }
      for (si in slotList.indices) {
        if (!slotBoundAny[si]) {
          val slot = slotList[si]
          unboundDetails.add("${slot.materialName}#${slot.slotParam}(missingParamOrFile)")
        }
      }
    }

    if (unboundDetails.isNotEmpty()) {
      val miSample = directInstances?.size ?: -1
      Log.w(
        "LumenSample",
        "GPU TexComp: ${unboundDetails.size}/${bindings.size} slot(s) unbound (directMIs=$miSample) -> ${unboundDetails.take(10).joinToString(", ")}",
      )
    }
    if (boundSlotCount > 0) {
      val vramKb = (sharedPool?.totalVramBytes ?: totalUploadedVram) / 1024
      val uniqueCount = sharedPool?.totalTextures ?: ownedList.size
      Log.i(
        "LumenSample",
        "Bound $boundSlotCount/${bindings.size} ETC2 hardware texture slot(s) across $uniqueCount unique GPU textures ($vramKb KB VRAM)",
      )
    }
    return BoundTextures(ownedTextures = ownedList, poolKeys = acquiredPoolKeys, pool = sharedPool)
  }

  /**
   * Binds cached hardware-compressed `.ltex` textures onto [asset]'s Ubershader
   * [MaterialInstance]s and returns the created [Texture] handles for cleanup.
   */
  fun bindCompressedTextures(
    context: Context,
    engine: Engine,
    asset: FilamentAsset,
    layout: VisualizationGlbMaterials?,
    bindings: List<BoundSlot>,
  ): List<Texture> = bindCompressedTexturesPooled(
    context = context,
    engine = engine,
    asset = asset,
    layout = layout,
    bindings = bindings,
    sharedPool = null,
  ).ownedTextures

  fun serializeBindings(bindings: List<BoundSlot>): JSONArray {
    val arr = JSONArray()
    for (b in bindings) {
      arr.put(
        JSONObject()
          .put("m", b.materialIndex)
          .put("n", b.materialName)
          .put("s", b.slotParam)
          .put("f", b.ltexFileName)
          .put("ws", b.wrapS.ordinal)
          .put("wt", b.wrapT.ordinal)
          .put("mips", b.maxMipLevels),
      )
    }
    return arr
  }

  fun deserializeBindings(arr: JSONArray?): List<BoundSlot> {
    if (arr == null) return emptyList()
    val wrapValues = TextureSampler.WrapMode.entries
    val out = ArrayList<BoundSlot>(arr.length())
    for (i in 0 until arr.length()) {
      val obj = arr.optJSONObject(i) ?: continue
      val wsOrd = obj.optInt("ws", TextureSampler.WrapMode.REPEAT.ordinal)
      val wtOrd = obj.optInt("wt", TextureSampler.WrapMode.REPEAT.ordinal)
      out.add(
        BoundSlot(
          materialIndex = obj.optInt("m", -1),
          materialName = obj.optString("n"),
          slotParam = obj.optString("s"),
          ltexFileName = obj.optString("f"),
          wrapS = wrapValues.getOrElse(wsOrd) { TextureSampler.WrapMode.REPEAT },
          wrapT = wrapValues.getOrElse(wtOrd) { TextureSampler.WrapMode.REPEAT },
          maxMipLevels = obj.optInt("mips", Int.MAX_VALUE).coerceAtLeast(1),
        ),
      )
    }
    return out
  }

  private fun toWrapMode(glWrap: Int): TextureSampler.WrapMode = when (glWrap) {
    33071 -> TextureSampler.WrapMode.CLAMP_TO_EDGE
    33648 -> TextureSampler.WrapMode.MIRRORED_REPEAT
    else -> TextureSampler.WrapMode.REPEAT
  }

  private fun buildMicroThumbPng(src: Bitmap): ByteArray {
    val thumb = Bitmap.createScaledBitmap(src, 16, 16, true)
    val out = ByteArrayOutputStream(512)
    thumb.compress(Bitmap.CompressFormat.PNG, 100, out)
    if (thumb !== src) thumb.recycle()
    return out.toByteArray()
  }

  private fun sha1(bytes: ByteArray): String =
    MessageDigest.getInstance("SHA-1")
      .digest(bytes)
      .joinToString("") { "%02x".format(it) }
      .take(18)
}
